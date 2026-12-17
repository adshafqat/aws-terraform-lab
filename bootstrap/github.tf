locals {
  owner = "adshafqat@22418900"              # name@owner-id (GitHub immutable sub format)
  repo  = "aws-terraform-lab@1495131584"    # name@repo-id
  subs = {
    apply = ["repo:${local.owner}/${local.repo}:environment:sandbox"]
  }
}

# Tells AWS: trust ID tokens signed by GitHub Actions
resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://token.actions.githubusercontent.com"   # must equal the token's iss
  client_id_list = ["sts.amazonaws.com"]                           # allowed aud values
}

# The role the workflow assumes (gh-apply)
resource "aws_iam_role" "gh" {
  for_each           = local.subs                                  
  name               = "gh-${each.key}"
  assume_role_policy = data.aws_iam_policy_document.trust[each.key].json
}


# The rule on the role: which GitHub jobs may assume it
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
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = each.value
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:ref"
      values   = ["refs/heads/main"]
    }
  }
}


# What the role can do: admin in the sandbox only; narrowed on day 13
resource "aws_iam_role_policy_attachment" "apply_admin" {
  role       = aws_iam_role.gh["apply"].name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}

output "apply_role_arn" { value = aws_iam_role.gh["apply"].arn }