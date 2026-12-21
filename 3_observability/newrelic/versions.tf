# New Relic configuration as code: SLOs, alerts and dashboards.
# Credentials come from env vars, never from files in git:
#   NEW_RELIC_API_KEY (User key), NEW_RELIC_ACCOUNT_ID, NEW_RELIC_REGION (EU|US)
# State is local for the demo; in the platform it would sit in the same S3
# backend as 2_infrastructure (one state per New Relic account).
terraform {
  required_version = ">= 1.10"
  required_providers {
    newrelic = {
      source  = "newrelic/newrelic"
      version = "~> 3.104"
    }
  }
}

provider "newrelic" {}

# The account the provider is configured for (NEW_RELIC_ACCOUNT_ID).
data "newrelic_account" "this" {}
