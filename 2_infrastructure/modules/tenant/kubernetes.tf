# Kubernetes side of a tenant: namespace, quota, defaults, RBAC, workload
# service account and a tenant-scoped SecretStore.

locals {
  # Kubernetes group the team's SSO role is mapped to via the EKS access entry.
  admins_group = "tenant:${var.name}:admins"
}

# --- Namespace with Pod Security Admission "restricted" ---

resource "kubernetes_namespace_v1" "this" {
  metadata {
    name = var.name
    labels = {
      "platform.hrs/tenant"                        = var.name
      "platform.hrs/tier"                          = var.tier
      "platform.hrs/environment"                   = var.environment
      "cost-center"                                = var.cost_center
      "pod-security.kubernetes.io/enforce"         = "restricted"
      "pod-security.kubernetes.io/enforce-version" = "latest"
      "pod-security.kubernetes.io/warn"            = "restricted"
      "pod-security.kubernetes.io/audit"           = "restricted"
    }
  }
}

# --- Fair share: quota + defaults so one team cannot starve the cluster ---

resource "kubernetes_resource_quota_v1" "this" {
  metadata {
    name      = "tenant-quota"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
  }
  spec {
    hard = {
      "requests.cpu"           = var.quota.requests_cpu
      "requests.memory"        = var.quota.requests_memory
      "limits.memory"          = var.quota.limits_memory
      "pods"                   = var.quota.pods
      "persistentvolumeclaims" = 10
      "services.loadbalancers" = 0 # use the shared ALB (Ingress), not per-team NLBs
      "services.nodeports"     = 0
    }
  }
}

resource "kubernetes_limit_range_v1" "this" {
  metadata {
    name      = "tenant-defaults"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
  }
  spec {
    limit {
      type = "Container"
      default_request = {
        cpu    = "100m"
        memory = "128Mi"
      }
      default = {
        memory = "512Mi" # memory limit only: CPU limits cause throttling, requests guarantee share
      }
      max = {
        cpu    = "4"
        memory = "16Gi"
      }
    }
  }
}

# --- RBAC: team SSO role -> group -> "edit" in its own namespace only ---
# "edit" cannot modify Roles/RoleBindings, quotas or network policies.

resource "aws_eks_access_entry" "admins" {
  cluster_name      = var.cluster_name
  principal_arn     = var.admin_role_arn
  kubernetes_groups = [local.admins_group]
  type              = "STANDARD"
}

resource "kubernetes_role_binding_v1" "admins" {
  metadata {
    name      = "tenant-admins"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
  }
  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "ClusterRole"
    name      = "edit"
  }
  subject {
    kind      = "Group"
    name      = local.admins_group
    api_group = "rbac.authorization.k8s.io"
  }
}

# --- Workload identity: one service account bound to the tenant IRSA role ---

resource "kubernetes_service_account_v1" "workload" {
  metadata {
    name      = "workload"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
    annotations = {
      "eks.amazonaws.com/role-arn" = aws_iam_role.workload.arn
    }
  }
}

# Tenant-scoped SecretStore: External Secrets reads Secrets Manager using
# this tenant's own role, so it can only see tenants/<env>/<name>/*.
resource "kubectl_manifest" "secret_store" {
  yaml_body = yamlencode({
    apiVersion = "external-secrets.io/v1"
    kind       = "SecretStore"
    metadata = {
      name      = "aws-secrets-manager"
      namespace = kubernetes_namespace_v1.this.metadata[0].name
    }
    spec = {
      provider = {
        aws = {
          service = "SecretsManager"
          region  = local.region
          auth = {
            jwt = { serviceAccountRef = { name = kubernetes_service_account_v1.workload.metadata[0].name } }
          }
        }
      }
    }
  })
}
