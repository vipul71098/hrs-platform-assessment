# Cluster-wide add-ons every tenant relies on, installed once per cluster:
# Karpenter (nodes), AWS LB Controller (ingress), Argo CD (deploys),
# Kyverno (admission policy) and External Secrets (secrets sync).

locals {
  # Core controllers run on the tainted system node group.
  system_scheduling = {
    nodeSelector = { "node-role" = "system" }
    tolerations  = [{ key = "CriticalAddonsOnly", operator = "Exists" }]
  }
}

# --- Karpenter: node provisioning, Spot + Graviton, consolidation ---

resource "helm_release" "karpenter" {
  name       = "karpenter"
  namespace  = "kube-system"
  repository = "oci://public.ecr.aws/karpenter"
  chart      = "karpenter"
  version    = var.chart_versions.karpenter
  wait       = true

  values = [yamlencode(merge(local.system_scheduling, {
    serviceAccount = { name = "karpenter" }
    settings = {
      clusterName       = var.cluster_name
      interruptionQueue = var.karpenter_queue_name
    }
    controller = {
      resources = {
        requests = { cpu = "500m", memory = "512Mi" }
        limits   = { memory = "1Gi" }
      }
    }
  }))]
}

resource "kubectl_manifest" "node_class" {
  yaml_body = yamlencode({
    apiVersion = "karpenter.k8s.aws/v1"
    kind       = "EC2NodeClass"
    metadata   = { name = "default" }
    spec = {
      role             = var.karpenter_node_role_name
      amiSelectorTerms = [{ alias = "al2023@latest" }]
      subnetSelectorTerms = [{
        tags = { "karpenter.sh/discovery" = var.cluster_name }
      }]
      securityGroupSelectorTerms = [{
        tags = { "karpenter.sh/discovery" = var.cluster_name }
      }]
      metadataOptions = {
        httpEndpoint            = "enabled"
        httpTokens              = "required"
        httpPutResponseHopLimit = 1
      }
      blockDeviceMappings = [{
        deviceName = "/dev/xvda"
        ebs = {
          volumeSize = "50Gi"
          volumeType = "gp3"
          encrypted  = true
        }
      }]
    }
  })

  depends_on = [helm_release.karpenter]
}

resource "kubectl_manifest" "node_pool_general" {
  yaml_body = yamlencode({
    apiVersion = "karpenter.sh/v1"
    kind       = "NodePool"
    metadata   = { name = "general" }
    spec = {
      template = {
        spec = {
          nodeClassRef = { group = "karpenter.k8s.aws", kind = "EC2NodeClass", name = "default" }
          requirements = [
            { key = "kubernetes.io/arch", operator = "In", values = ["arm64", "amd64"] },
            { key = "karpenter.sh/capacity-type", operator = "In", values = var.capacity_types },
            { key = "karpenter.k8s.aws/instance-category", operator = "In", values = ["c", "m", "r"] },
            { key = "karpenter.k8s.aws/instance-generation", operator = "Gt", values = ["6"] },
          ]
          expireAfter = "720h" # recycle nodes monthly: fresh AMIs, no drift
        }
      }
      limits = { cpu = tostring(var.cpu_limit) }
      disruption = {
        consolidationPolicy = "WhenEmptyOrUnderutilized"
        consolidateAfter    = "1m"
        budgets             = [{ nodes = "10%" }]
      }
    }
  })

  depends_on = [kubectl_manifest.node_class]
}

# Dedicated tier: tainted per-tenant nodes. Kyverno (policies/dedicated-tier.yaml.tftpl)
# injects the matching toleration + nodeSelector for tenants with tier=dedicated.
resource "kubectl_manifest" "node_pool_dedicated" {
  yaml_body = yamlencode({
    apiVersion = "karpenter.sh/v1"
    kind       = "NodePool"
    metadata   = { name = "dedicated" }
    spec = {
      template = {
        spec = {
          nodeClassRef = { group = "karpenter.k8s.aws", kind = "EC2NodeClass", name = "default" }
          requirements = [
            { key = "karpenter.sh/capacity-type", operator = "In", values = ["on-demand"] },
            { key = "karpenter.k8s.aws/instance-category", operator = "In", values = ["m", "r"] },
            { key = "platform.hrs/tenant", operator = "Exists" },
          ]
          taints = [{ key = "platform.hrs/dedicated", value = "true", effect = "NoSchedule" }]
        }
      }
      limits = { cpu = tostring(var.cpu_limit / 4) }
      disruption = {
        consolidationPolicy = "WhenEmptyOrUnderutilized"
        consolidateAfter    = "5m"
      }
    }
  })

  depends_on = [kubectl_manifest.node_class]
}

# --- Ingress: one shared ALB per environment via IngressGroup ---

resource "helm_release" "aws_lbc" {
  name       = "aws-load-balancer-controller"
  namespace  = "kube-system"
  repository = "https://aws.github.io/eks-charts"
  chart      = "aws-load-balancer-controller"
  version    = var.chart_versions.aws_lbc

  values = [yamlencode(merge(local.system_scheduling, {
    clusterName    = var.cluster_name
    region         = var.region
    vpcId          = var.vpc_id
    replicaCount   = 2
    serviceAccount = { name = "aws-load-balancer-controller" }
  }))]

  depends_on = [helm_release.karpenter]
}

# --- GitOps: Argo CD, one AppProject per tenant (created by modules/tenant) ---

resource "helm_release" "argo_cd" {
  name             = "argo-cd"
  namespace        = "argocd"
  create_namespace = true
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = var.chart_versions.argo_cd

  values = [yamlencode({
    global = { domain = "argocd.internal" }
    configs = {
      params = { "server.insecure" = true } # TLS terminates at the internal ALB
      cm = {
        "exec.enabled"                       = false
        "admin.enabled"                      = false # SSO only
        "application.resourceTrackingMethod" = "annotation"
      }
    }
    dex            = { enabled = false }
    controller     = { replicas = 2 } # sharded application controller; raise with tenant count
    server         = { replicas = 2 }
    repoServer     = { replicas = 2 }
    applicationSet = { replicas = 2 }
  })]

  depends_on = [helm_release.karpenter]
}

# --- Admission policy ---

resource "helm_release" "kyverno" {
  name             = "kyverno"
  namespace        = "kyverno"
  create_namespace = true
  repository       = "https://kyverno.github.io/kyverno/"
  chart            = "kyverno"
  version          = var.chart_versions.kyverno

  values = [yamlencode({
    admissionController  = { replicas = 3 }
    backgroundController = { replicas = 2 }
    cleanupController    = { replicas = 2 }
    reportsController    = { replicas = 2 }
  })]

  depends_on = [helm_release.karpenter]
}

resource "kubectl_manifest" "policies" {
  for_each = fileset("${path.module}/policies", "*.yaml.tftpl")

  yaml_body = templatefile("${path.module}/policies/${each.value}", {
    ecr_registry = "${var.account_id}.dkr.ecr.${var.region}.amazonaws.com"
  })

  depends_on = [helm_release.kyverno]
}

# --- Secrets: tenants sync from Secrets Manager with their own IRSA role ---

resource "helm_release" "external_secrets" {
  name             = "external-secrets"
  namespace        = "external-secrets"
  create_namespace = true
  repository       = "https://charts.external-secrets.io"
  chart            = "external-secrets"
  version          = var.chart_versions.external_secrets

  # No controller-wide AWS permissions: each tenant SecretStore authenticates
  # with that tenant's service account, so one tenant cannot read another's secrets.
  values = [yamlencode({
    replicaCount = 2
  })]

  depends_on = [helm_release.karpenter]
}
