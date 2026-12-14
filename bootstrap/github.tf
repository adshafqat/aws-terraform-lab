locals {
  repo = "adshafqat/aws-terraform-lab"
  subs = {                                          # map key → role name suffix; value → allowed sub claims
    plan  = ["repo:${local.repo}:pull_request", "repo:${local.repo}:ref:refs/heads/main"]
    apply = ["repo:${local.repo}:environment:sandbox"]
  }
}

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"   # must equal the token's iss
  client_id_list = ["sts.amazonaws.com"]                           # allowed aud values
  # thumbprint_list: optional since provider 5.81; AWS validates GitHub via its trusted CA store
}

data "aws_iam_policy_document" "trust" {
  for_each = local.subs
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]                    # NOT sts:AssumeRole
    principals {
      type        = "Federated"                                    # an IdP, not an AWS principal
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = each.value                                        # list = OR; separate conditions = AND
    }
  }
}

resource "aws_iam_role" "gh" {
  for_each           = local.subs                                  # → aws_iam_role.gh["plan"], gh["apply"]
  name               = "gh-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.trust[each.key].json
}

resource "aws_iam_role_policy_attachment" "plan_ro" {
  role       = aws_iam_role.gh["plan"].name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}
resource "aws_iam_role_policy_attachment" "apply_admin" {
  role       = aws_iam_role.gh["apply"].name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"      # sandbox only; boundary on day 13
}

data "aws_iam_policy_document" "plan_lock" {
  statement {
    actions   = ["s3:PutObject", "s3:DeleteObject"]               # plan must take/release the lock
    resources = ["${aws_s3_bucket.state.arn}/*.tflock"]           # ReadOnlyAccess already covers GetObject
  }
}
resource "aws_iam_role_policy" "plan_lock" {
  role   = aws_iam_role.gh["plan"].id
  policy = data.aws_iam_policy_document.plan_lock.json
  # no name → provider generates "terraform-2026…". Fixed in Test yourself #1.
}

output "plan_role_arn"  { value = aws_iam_role.gh["plan"].arn }
output "apply_role_arn" { value = aws_iam_role.gh["apply"].arn }