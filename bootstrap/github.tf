variable "github_repo" { type = string }  # "yourname/aws-terraform-lab", set via TF_VAR_github_repo

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

locals {
  oidc = "token.actions.githubusercontent.com"
  subs = {
    plan  = ["repo:${var.github_repo}:pull_request", "repo:${var.github_repo}:ref:refs/heads/main"]
    apply = ["repo:${var.github_repo}:environment:sandbox"]
  }
}

data "aws_iam_policy_document" "trust" {
  for_each = local.subs
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"          # StringEquals, never StringLike with "repo:*"
      variable = "${local.oidc}:sub"
      values   = each.value
    }
  }
}x

resource "aws_iam_role" "gh" {
  for_each             = local.subs
  name                 = "gh-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.trust[each.key].json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "plan_ro" {
  role       = aws_iam_role.gh["plan"].name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "plan_lock" {
  statement {
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/*.tflock"]  # plan may lock, never write state
  }
}

resource "aws_iam_role_policy" "plan_lock" {
  name = "state-lock-only"  
  role   = aws_iam_role.gh["plan"].id
  policy = data.aws_iam_policy_document.plan_lock.json
}

resource "aws_iam_role_policy_attachment" "apply_admin" {
  role       = aws_iam_role.gh["apply"].name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"   # sandbox only; boundary on day 13
}

output "gh_role_arns" { value = { for k, r in aws_iam_role.gh : k => r.arn } }