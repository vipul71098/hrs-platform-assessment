# Links and ids printed after apply.
output "dashboard_url" {
  description = "Platform dashboard (SLOs, resources, pipelines, tenant drill-down)."
  value       = newrelic_one_dashboard.platform.permalink
}

output "alert_policy_id" {
  description = "Alert policy holding all platform conditions."
  value       = newrelic_alert_policy.platform.id
}

output "service_levels" {
  description = "SLI guids per tenant, for burn-rate alerts or extra dashboards."
  value = { for t in var.tenants : t => {
    availability = newrelic_service_level.availability[t].sli_guid
    latency      = newrelic_service_level.latency[t].sli_guid
  } }
}
