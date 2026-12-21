# Argo CD AppProject: the tenant can only deploy into its own namespace,
# cannot create cluster-scoped objects, and cannot override platform guardrails.
resource "kubectl_manifest" "app_project" {
  yaml_body = yamlencode({
    apiVersion = "argoproj.io/v1alpha1"
    kind       = "AppProject"
    metadata = {
      name      = var.name
      namespace = "argocd"
    }
    spec = {
      description  = "Tenant ${var.name}"
      sourceRepos  = [var.gitops_repo_url]
      destinations = [{ server = "https://kubernetes.default.svc", namespace = var.name }]

      clusterResourceWhitelist = [] # nothing cluster-scoped
      namespaceResourceBlacklist = [
        { group = "", kind = "ResourceQuota" },
        { group = "", kind = "LimitRange" },
        { group = "networking.k8s.io", kind = "NetworkPolicy" },
        { group = "rbac.authorization.k8s.io", kind = "Role" },
        { group = "rbac.authorization.k8s.io", kind = "RoleBinding" },
      ]

      roles = [{
        name     = "admins"
        policies = ["p, proj:${var.name}:admins, applications, *, ${var.name}/*, allow"]
        groups   = [local.admins_group]
      }]
    }
  })
}

# Root Application: everything under tenants/<env>/<name>/ in the GitOps repo
# is synced into the namespace. Onboarding a service = adding a folder.
resource "kubectl_manifest" "root_app" {
  yaml_body = yamlencode({
    apiVersion = "argoproj.io/v1alpha1"
    kind       = "Application"
    metadata = {
      name       = "${var.name}-root"
      namespace  = "argocd"
      finalizers = ["resources-finalizer.argocd.argoproj.io"]
    }
    spec = {
      project = var.name
      source = {
        repoURL        = var.gitops_repo_url
        targetRevision = "main"
        path           = "tenants/${var.environment}/${var.name}"
        directory      = { recurse = true }
      }
      destination = { server = "https://kubernetes.default.svc", namespace = var.name }
      syncPolicy = {
        automated   = { prune = true, selfHeal = true }
        syncOptions = ["CreateNamespace=false"]
      }
    }
  })

  depends_on = [kubectl_manifest.app_project]
}
