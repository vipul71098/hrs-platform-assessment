# Default deny both ways, then allow only what a typical service needs.
# Tenants cannot change these: NetworkPolicy is outside the "edit" role and
# blacklisted in their Argo CD AppProject. Cross-team traffic is an explicit
# opt-in through var.allow_ingress_from (reviewed in the platform repo).

locals {
  ns = kubernetes_namespace_v1.this.metadata[0].name
}

resource "kubernetes_network_policy_v1" "default_deny" {
  metadata {
    name      = "default-deny"
    namespace = local.ns
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress", "Egress"]
  }
}

resource "kubernetes_network_policy_v1" "same_namespace" {
  metadata {
    name      = "allow-same-namespace"
    namespace = local.ns
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress", "Egress"]
    ingress {
      from {
        pod_selector {}
      }
    }
    egress {
      to {
        pod_selector {}
      }
    }
  }
}

resource "kubernetes_network_policy_v1" "dns" {
  metadata {
    name      = "allow-dns"
    namespace = local.ns
  }
  spec {
    pod_selector {}
    policy_types = ["Egress"]
    egress {
      to {
        namespace_selector {
          match_labels = { "kubernetes.io/metadata.name" = "kube-system" }
        }
        pod_selector {
          match_labels = { "k8s-app" = "kube-dns" }
        }
      }
      ports {
        port     = "53"
        protocol = "UDP"
      }
      ports {
        port     = "53"
        protocol = "TCP"
      }
    }
  }
}

# North-south: ALB (IP target mode) sends traffic from the public subnets.
resource "kubernetes_network_policy_v1" "from_alb" {
  metadata {
    name      = "allow-from-alb"
    namespace = local.ns
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress"]
    ingress {
      dynamic "from" {
        for_each = var.public_subnet_cidrs
        content {
          ip_block {
            cidr = from.value
          }
        }
      }
    }
  }
}

resource "kubernetes_network_policy_v1" "to_platform" {
  metadata {
    name      = "allow-to-platform-services"
    namespace = local.ns
  }
  spec {
    pod_selector {}
    policy_types = ["Egress"]

    # Telemetry to the OpenTelemetry collector (OTLP gRPC/HTTP).
    egress {
      to {
        namespace_selector {
          match_labels = { "kubernetes.io/metadata.name" = var.observability_namespace }
        }
      }
      ports {
        port     = "4317"
        protocol = "TCP"
      }
      ports {
        port     = "4318"
        protocol = "TCP"
      }
    }

    # Shared PostgreSQL.
    egress {
      dynamic "to" {
        for_each = var.database_subnet_cidrs
        content {
          ip_block {
            cidr = to.value
          }
        }
      }
      ports {
        port     = "5432"
        protocol = "TCP"
      }
    }

    # HTTPS to AWS APIs (via VPC endpoints) and external APIs.
    # Instance metadata is excluded: pods use IRSA, never the node role.
    egress {
      to {
        ip_block {
          cidr   = "0.0.0.0/0"
          except = ["169.254.169.254/32"]
        }
      }
      ports {
        port     = "443"
        protocol = "TCP"
      }
    }
  }
}

resource "kubernetes_network_policy_v1" "from_tenants" {
  count = length(var.allow_ingress_from) > 0 ? 1 : 0

  metadata {
    name      = "allow-from-approved-tenants"
    namespace = local.ns
  }
  spec {
    pod_selector {}
    policy_types = ["Ingress"]
    ingress {
      dynamic "from" {
        for_each = var.allow_ingress_from
        content {
          namespace_selector {
            match_labels = { "kubernetes.io/metadata.name" = from.value }
          }
        }
      }
    }
  }
}
