# Inputs. Onboarding a tenant to monitoring = adding its name to `tenants`.
variable "tenants" {
  description = "Tenant names (= namespace names = tenant.id in telemetry)."
  type        = list(string)
  default     = ["team-booking", "team-search", "team-payments"]
}

variable "availability_target" {
  description = "SLO: % of server requests that must not fail, over 7 days."
  type        = number
  default     = 99.5
}

variable "latency_threshold_ms" {
  description = "SLI: a request is 'fast' when it completes within this many ms."
  type        = number
  default     = 500
}

variable "latency_target" {
  description = "SLO: % of server requests that must be fast, over 7 days."
  type        = number
  default     = 95
}

variable "alert_email" {
  description = "Where alert notifications go. Empty = alerts open incidents in New Relic only."
  type        = string
  default     = ""
}
