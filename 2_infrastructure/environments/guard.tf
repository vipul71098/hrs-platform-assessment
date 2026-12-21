# Wrong-environment guard. Each environment lives in its own AWS account and
# keeps its state in a bucket in that account (<env>/backend.hcl).
# The plan stops here, before any resource is read or changed, if:
#   1. the credentials belong to a different account than the tfvars expect, or
#   2. terraform init was run with another environment's backend.hcl.
variable "backend_state_file" {
  description = "File where terraform init recorded the backend. Leave null; only tests point it at fixtures."
  type        = string
  default     = null
}

locals {
  # terraform init records the chosen backend in .terraform/terraform.tfstate.
  # The file is absent when validating without a backend (CI), so null skips check 2.
  initialised_backend = try(jsondecode(file(coalesce(var.backend_state_file, "${path.root}/.terraform/terraform.tfstate"))).backend.config, null)
  expected_backend = {
    bucket = "hrs-terraform-state-${var.account_id}"
    key    = "platform/${var.environment}/terraform.tfstate"
  }
}

data "aws_caller_identity" "guard" {
  lifecycle {
    postcondition {
      condition     = self.account_id == var.account_id
      error_message = "Wrong AWS account: credentials are for ${self.account_id}, but ${var.environment}/terraform.tfvars expects ${var.account_id}. Switch credentials, then run: terraform init -reconfigure -backend-config=${var.environment}/backend.hcl"
    }
    postcondition {
      condition = local.initialised_backend == null || (
        try(local.initialised_backend.bucket, "") == local.expected_backend.bucket &&
        try(local.initialised_backend.key, "") == local.expected_backend.key
      )
      error_message = "Backend mismatch: initialised against s3://${try(local.initialised_backend.bucket, "?")}/${try(local.initialised_backend.key, "?")}, but ${var.environment} expects s3://${local.expected_backend.bucket}/${local.expected_backend.key}. Run: terraform init -reconfigure -backend-config=${var.environment}/backend.hcl"
    }
  }
}

# Shows in every plan which account the guard verified.
output "verified_account_id" {
  description = "AWS account the plan ran against, checked against var.account_id."
  value       = data.aws_caller_identity.guard.account_id
}
