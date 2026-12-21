# Wrong-environment guard. Each environment lives in its own AWS account and
# keeps its state in a bucket in that account (<env>/backend.hcl).
# If the credentials in use belong to a different account than the tfvars
# expect (e.g. prod values with uat credentials, or a stale init), the plan
# stops here before any resource is read or changed.
data "aws_caller_identity" "guard" {
  lifecycle {
    postcondition {
      condition     = self.account_id == var.account_id
      error_message = "Wrong AWS account: credentials are for ${self.account_id}, but ${var.environment}/terraform.tfvars expects ${var.account_id}. Switch credentials, then run: terraform init -reconfigure -backend-config=${var.environment}/backend.hcl"
    }
  }
}

# Shows in every plan which account the guard verified.
output "verified_account_id" {
  description = "AWS account the plan ran against, checked against var.account_id."
  value       = data.aws_caller_identity.guard.account_id
}
