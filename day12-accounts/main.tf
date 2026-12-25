variable "accounts" {
  type    = set(string)
  default = ["a", "b"]
}

data "aws_caller_identity" "me" {}
data "aws_partition" "p" {}
data "aws_region" "r" {}
data "aws_iam_user" "me" { user_name = "adeel-admin" }
data "aws_iam_role" "gh_apply" { name = "gh-apply" }

locals {
  sm  = "arn:${data.aws_partition.p.partition}:secretsmanager:${data.aws_region.r.region}:${data.aws_caller_identity.me.account_id}:secret"
  iam = "arn:${data.aws_partition.p.partition}:iam::${data.aws_caller_identity.me.account_id}"
}

# ---------- boundary: the MOST any workload role in account k can ever do ----------
data "aws_iam_policy_document" "boundary" {
  for_each = var.accounts
  statement {
    sid       = "ReadOwnAccountSecretsOnly"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = ["${local.sm}:lab/day12/${each.key}/*"]
  }
}

resource "aws_iam_policy" "boundary" {
  for_each = var.accounts
  name     = "day12-boundary-${each.key}"
  policy   = data.aws_iam_policy_document.boundary[each.key].json
}

# ---------- deployer role per account: the pipeline hops into this ----------
data "aws_iam_policy_document" "deploy_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = [data.aws_iam_role.gh_apply.arn, data.aws_iam_user.me.arn] # pipeline + you (local breaks)
    }
  }
}

resource "aws_iam_role" "deploy" {
  for_each             = var.accounts
  name                 = "day12-deploy-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.deploy_trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "deploy" {
  for_each = var.accounts

  statement {
    sid = "ManageOwnSecretObjects"
    actions = [
      "secretsmanager:CreateSecret", "secretsmanager:DeleteSecret", "secretsmanager:DescribeSecret",
      "secretsmanager:GetResourcePolicy", "secretsmanager:UpdateSecret",
      "secretsmanager:TagResource", "secretsmanager:UntagResource",
    ]
    resources = ["${local.sm}:lab/day12/${each.key}/*"]
  }

  statement {
    sid       = "CreateOrChangeRolesOnlyWithOurBoundary"
    actions   = ["iam:CreateRole", "iam:PutRolePolicy", "iam:DeleteRolePolicy", "iam:PutRolePermissionsBoundary"]
    resources = ["${local.iam}:role/day12-${each.key}-*"]
    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.boundary[each.key].arn]
    }
  }

  statement {
    sid = "ReadAndDeleteOwnRoles"
    actions = [
      "iam:GetRole", "iam:GetRolePolicy", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole", "iam:TagRole", "iam:UntagRole",
      "iam:UpdateAssumeRolePolicy", "iam:UpdateRole", "iam:DeleteRole",
    ]
    resources = ["${local.iam}:role/day12-${each.key}-*"]
  }

  statement {
    sid       = "NeverTouchSecretValues"
    effect    = "Deny"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:PutSecretValue", "secretsmanager:BatchGetSecretValue"]
    resources = ["*"]
  }

  statement {
    sid       = "NeverLoosenTheCeiling"
    effect    = "Deny"
    actions   = ["iam:DeleteRolePermissionsBoundary", "iam:CreatePolicyVersion", "iam:DeletePolicy", "iam:DeletePolicyVersion", "iam:SetDefaultPolicyVersion"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "deploy" {
  for_each = var.accounts
  name     = "day12-deploy-${each.key}"
  role     = aws_iam_role.deploy[each.key].id
  policy   = data.aws_iam_policy_document.deploy[each.key].json
}
