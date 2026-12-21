# GitHub Actions authenticates to AWS with short-lived OIDC tokens: no stored keys.
# Each tenant gets its own CI role (modules/tenant) trusted only for its repos.
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}
