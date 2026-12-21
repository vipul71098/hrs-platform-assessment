# AWS side of a tenant: workload role (IRSA), DB secret placeholder, ECR
# repositories and the GitHub Actions CI role. Every permission is scoped
# to this tenant's prefix, path or repositories.

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

locals {
  region       = data.aws_region.current.region
  account_id   = data.aws_caller_identity.current.account_id
  role_prefix  = "${var.cluster_name}-${var.name}"
  s3_prefix    = "${var.artifacts_bucket_arn}/${var.name}"
  secrets_path = "tenants/${var.environment}/${var.name}"
  secrets_arn  = "arn:aws:secretsmanager:${local.region}:${local.account_id}:secret:${local.secrets_path}/*"

  # Prod pipelines must run in a GitHub "prod" environment (required reviewers);
  # dev and uat accept any ref of the tenant's repos.
  ci_subjects = [
    for r in var.github_repos :
    var.environment == "prod" ? "repo:${var.github_org}/${r}:environment:prod" : "repo:${var.github_org}/${r}:*"
  ]
}

# ---------------------------------------------------------------------------
# Workload role (IRSA): only this tenant's service accounts can assume it,
# and it only reaches this tenant's S3 prefix and secrets path.
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "workload_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [var.oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${var.oidc_provider}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringLike"
      variable = "${var.oidc_provider}:sub"
      values   = ["system:serviceaccount:${var.name}:*"]
    }
  }
}

resource "aws_iam_role" "workload" {
  name               = "${local.role_prefix}-workload"
  assume_role_policy = data.aws_iam_policy_document.workload_trust.json
}

data "aws_iam_policy_document" "workload" {
  statement {
    sid       = "OwnArtifactsPrefix"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${local.s3_prefix}/*"]
  }

  statement {
    sid       = "ListOwnPrefixOnly"
    actions   = ["s3:ListBucket"]
    resources = [var.artifacts_bucket_arn]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["${var.name}/*"]
    }
  }

  statement {
    sid       = "OwnSecrets"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = [local.secrets_arn]
  }

  statement {
    sid       = "DecryptViaOwnServicesOnly"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [var.data_kms_key_arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["s3.${local.region}.amazonaws.com", "secretsmanager.${local.region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "workload" {
  name   = "tenant-scope"
  role   = aws_iam_role.workload.id
  policy = data.aws_iam_policy_document.workload.json
}

# Placeholder for the tenant DB credentials, created by the platform DB bootstrap job.
resource "aws_secretsmanager_secret" "db" {
  name        = "${local.secrets_path}/db"
  description = "PostgreSQL credentials for tenant ${var.name}"
  kms_key_id  = var.data_kms_key_arn
}

# ---------------------------------------------------------------------------
# Container registry: <tenant>/<repo>, immutable tags, scan on push.
# ---------------------------------------------------------------------------

resource "aws_ecr_repository" "this" {
  for_each = toset(var.ecr_repositories)

  name                 = "${var.name}/${each.value}"
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  encryption_configuration {
    encryption_type = "KMS"
    kms_key         = var.data_kms_key_arn
  }
}

resource "aws_ecr_lifecycle_policy" "this" {
  for_each   = aws_ecr_repository.this
  repository = each.value.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Expire untagged images after 7 days"
        selection    = { tagStatus = "untagged", countType = "sinceImagePushed", countUnit = "days", countNumber = 7 }
        action       = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Keep the last 50 images"
        selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 50 }
        action       = { type = "expire" }
      },
    ]
  })
}

# ---------------------------------------------------------------------------
# CI role: GitHub Actions OIDC, only this tenant's repos, only its ECR repos.
# No cluster access at all: deployment goes through Git + Argo CD.
# ---------------------------------------------------------------------------

data "aws_iam_policy_document" "ci_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [var.github_oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.ci_subjects
    }
  }
}

resource "aws_iam_role" "ci" {
  name                 = "${local.role_prefix}-ci"
  assume_role_policy   = data.aws_iam_policy_document.ci_trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "ci" {
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"] # this action does not support resource-level permissions
  }

  statement {
    sid = "PushOwnRepos"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:DescribeImageScanFindings",
      "ecr:DescribeImages",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
    ]
    resources = [for r in aws_ecr_repository.this : r.arn]
  }

  statement {
    sid       = "UploadBuildArtifacts"
    actions   = ["s3:PutObject", "s3:GetObject"]
    resources = ["${local.s3_prefix}/ci/*"]
  }

  statement {
    sid       = "EncryptArtifacts"
    actions   = ["kms:GenerateDataKey", "kms:Decrypt"]
    resources = [var.data_kms_key_arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["s3.${local.region}.amazonaws.com", "ecr.${local.region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "ci" {
  name   = "tenant-ci"
  role   = aws_iam_role.ci.id
  policy = data.aws_iam_policy_document.ci.json
}
