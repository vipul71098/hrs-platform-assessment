# SLIs/SLOs per tenant service, as New Relic Service Levels.
# Both SLIs are computed from server spans the OTel SDK emits, so every tenant
# gets the same definition without writing any code.
# Requires the services to have reported data once (entities must exist).
locals {
  services = { for t in var.tenants : t => "${t}-orders-api" }
  span_filter = { for t, svc in local.services :
  t => "service.name = '${svc}' AND span.kind = 'server'" }
}

data "newrelic_entity" "service" {
  for_each = local.services
  name     = each.value
  domain   = "EXT"
  type     = "SERVICE"
}

resource "newrelic_service_level" "availability" {
  for_each    = local.services
  guid        = data.newrelic_entity.service[each.key].guid
  name        = "${each.key} availability"
  description = "Share of server requests that did not fail."

  events {
    account_id = data.newrelic_account.this.account_id
    valid_events {
      from  = "Span"
      where = local.span_filter[each.key]
    }
    bad_events {
      from  = "Span"
      where = "${local.span_filter[each.key]} AND otel.status_code = 'ERROR'"
    }
  }

  objective {
    target = var.availability_target
    time_window {
      rolling {
        count = 7
        unit  = "DAY"
      }
    }
  }
}

resource "newrelic_service_level" "latency" {
  for_each    = local.services
  guid        = data.newrelic_entity.service[each.key].guid
  name        = "${each.key} latency"
  description = "Share of server requests faster than ${var.latency_threshold_ms} ms."

  events {
    account_id = data.newrelic_account.this.account_id
    valid_events {
      from  = "Span"
      where = local.span_filter[each.key]
    }
    good_events {
      from  = "Span"
      where = "${local.span_filter[each.key]} AND duration.ms < ${var.latency_threshold_ms}"
    }
  }

  objective {
    target = var.latency_target
    time_window {
      rolling {
        count = 7
        unit  = "DAY"
      }
    }
  }
}
