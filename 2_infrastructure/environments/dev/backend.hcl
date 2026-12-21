# Remote state for dev: its own state file, encrypted, native S3 locking.
# Usage (from environments/): terraform init -reconfigure -backend-config=dev/backend.hcl
bucket       = "hrs-terraform-state-111111111111"
key          = "platform/dev/terraform.tfstate"
region       = "eu-central-1"
encrypt      = true
use_lockfile = true
