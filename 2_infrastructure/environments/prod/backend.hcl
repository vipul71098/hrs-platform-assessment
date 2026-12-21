# Remote state for prod: its own state file (and account), encrypted, native S3 locking.
# Usage (from environments/): terraform init -reconfigure -backend-config=prod/backend.hcl
bucket       = "hrs-terraform-state-333333333333"
key          = "platform/prod/terraform.tfstate"
region       = "eu-central-1"
encrypt      = true
use_lockfile = true
