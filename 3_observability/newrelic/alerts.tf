# Alerting. One policy for the platform; every condition is faceted by
# tenant.id so one definition covers all tenants and each incident names the
# tenant it belongs to (routing to the owning team happens in the workflow).
resource "newrelic_alert_policy" "platform" {
  name                = "HRS platform"
  incident_preference = "PER_CONDITION_AND_TARGET" # one incident per tenant/pod, not one per policy
}

# SLO fast burn: the 7-day error budget is being spent ~14x too fast (2% of
# the budget in 1 hour). Query and threshold come from New Relic's helper.
data "newrelic_service_level_alert_helper" "fast_burn" {
  for_each   = newrelic_service_level.availability
  alert_type = "fast_burn"
  sli_guid   = each.value.sli_guid
  slo_target = var.availability_target
  slo_period = 7
}

resource "newrelic_nrql_alert_condition" "slo_fast_burn" {
  for_each                     = data.newrelic_service_level_alert_helper.fast_burn
  policy_id                    = newrelic_alert_policy.platform.id
  name                         = "${each.key}: availability SLO fast burn"
  type                         = "static"
  enabled                      = true
  aggregation_window           = 3600
  slide_by                     = 60
  violation_time_limit_seconds = 86400

  nrql {
    query = each.value.nrql
  }

  critical {
    operator              = "above_or_equals"
    threshold             = each.value.threshold
    threshold_duration    = each.value.evaluation_period
    threshold_occurrences = "at_least_once"
  }
}

# Error rate: fast signal that does not wait for the budget maths.
resource "newrelic_nrql_alert_condition" "error_rate" {
  policy_id                    = newrelic_alert_policy.platform.id
  name                         = "Tenant error rate > 2%"
  type                         = "static"
  aggregation_window           = 300
  violation_time_limit_seconds = 86400

  nrql {
    query = "SELECT percentage(count(*), WHERE otel.status_code = 'ERROR') FROM Span WHERE span.kind = 'server' FACET tenant.id"
  }

  critical {
    operator              = "above"
    threshold             = 2
    threshold_duration    = 600
    threshold_occurrences = "all"
  }
  warning {
    operator              = "above"
    threshold             = 1
    threshold_duration    = 600
    threshold_occurrences = "all"
  }
}

resource "newrelic_nrql_alert_condition" "latency_p95" {
  policy_id                    = newrelic_alert_policy.platform.id
  name                         = "Tenant p95 latency > 1s"
  type                         = "static"
  aggregation_window           = 300
  violation_time_limit_seconds = 86400

  nrql {
    query = "SELECT percentile(duration.ms, 95) FROM Span WHERE span.kind = 'server' FACET tenant.id"
  }

  critical {
    operator              = "above"
    threshold             = 1000
    threshold_duration    = 600
    threshold_occurrences = "all"
  }
}

# Resource health: a container that stays not-ready (crash loop, OOM, failing probe).
resource "newrelic_nrql_alert_condition" "container_not_ready" {
  policy_id                    = newrelic_alert_policy.platform.id
  name                         = "Container not ready for 10 min"
  type                         = "static"
  aggregation_window           = 60
  violation_time_limit_seconds = 86400

  nrql {
    query = "SELECT min(k8s.container.ready) FROM Metric WHERE tenant.id IS NOT NULL FACET tenant.id, k8s.pod.name"
  }

  critical {
    operator              = "below"
    threshold             = 1
    threshold_duration    = 600
    threshold_occurrences = "all"
  }
}

# Pipeline performance: too many failed CI runs for a tenant.
resource "newrelic_nrql_alert_condition" "pipeline_failure_rate" {
  policy_id                    = newrelic_alert_policy.platform.id
  name                         = "Tenant CI failure rate > 20%"
  type                         = "static"
  aggregation_window           = 3600
  violation_time_limit_seconds = 86400

  nrql {
    query = "SELECT percentage(count(*), WHERE cicd.pipeline.result = 'failure') FROM Span WHERE service.name = 'ci-pipelines' AND cicd.pipeline.result IS NOT NULL FACET tenant.id"
  }

  critical {
    operator              = "above"
    threshold             = 20
    threshold_duration    = 3600
    threshold_occurrences = "all"
  }
}

# Monitoring the monitoring: the collector gateway stopped sending.
resource "newrelic_nrql_alert_condition" "telemetry_lost" {
  policy_id                    = newrelic_alert_policy.platform.id
  name                         = "No telemetry from cluster"
  type                         = "static"
  aggregation_window           = 60
  violation_time_limit_seconds = 86400

  nrql {
    query = "SELECT count(*) FROM Metric WHERE k8s.cluster.name IS NOT NULL FACET k8s.cluster.name"
  }

  critical {
    operator              = "below"
    threshold             = 1
    threshold_duration    = 300
    threshold_occurrences = "all"
  }

  expiration_duration            = 600
  open_violation_on_expiration   = true
  close_violations_on_expiration = false
}

# Optional e-mail notification for every incident of the policy.
resource "newrelic_notification_destination" "email" {
  count = var.alert_email == "" ? 0 : 1
  name  = "HRS platform on-call"
  type  = "EMAIL"
  property {
    key   = "email"
    value = var.alert_email
  }
}

resource "newrelic_notification_channel" "email" {
  count          = var.alert_email == "" ? 0 : 1
  name           = "HRS platform e-mail"
  type           = "EMAIL"
  destination_id = newrelic_notification_destination.email[0].id
  product        = "IINT"
  property {
    key   = "subject"
    value = "{{issueTitle}}"
  }
}

resource "newrelic_workflow" "platform" {
  count                 = var.alert_email == "" ? 0 : 1
  name                  = "HRS platform incidents"
  muting_rules_handling = "NOTIFY_ALL_ISSUES"

  issues_filter {
    name = "platform policy"
    type = "FILTER"
    predicate {
      attribute = "labels.policyIds"
      operator  = "EXACTLY_MATCHES"
      values    = [newrelic_alert_policy.platform.id]
    }
  }

  destination {
    channel_id = newrelic_notification_channel.email[0].id
  }
}
