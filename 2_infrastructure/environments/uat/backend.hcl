# Remote state for uat: its own state file, encrypted, native S3 locking.
# Usage (from environments/): terraform init -reconfigure -backend-config=uat/backend.hcl
bucket       = "hrs-terraform-state-222222222222"
key          = "platform/uat/terraform.tfstate"
region       = "eu-central-1"
encrypt      = true
use_lockfile = true
