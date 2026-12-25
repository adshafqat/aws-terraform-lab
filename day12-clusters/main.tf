variable "clusters" {
  type    = set(string)
  default = ["a", "b"]
}

variable "github_sub_prefix" {
  type    = string
  default = "repo:adshafqat@22418900/aws-terraform-lab@1495131584" # sed below fills in repo:<owner>@<owner-id>/aws-terraform-lab@<repo-id>
}

variable "state_bucket" {
  type = string # comes from TF_VAR_state_bucket (the TF_STATE_BUCKET secret) in the pipeline
}

data "aws_caller_identity" "me" {}
data "aws_partition" "p" {}
data "aws_region" "r" {}

data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

locals {
  p     = data.aws_partition.p.partition
  sm    = "arn:${local.p}:secretsmanager:${data.aws_region.r.region}:${data.aws_caller_identity.me.account_id}:secret"
  iam   = "arn:${local.p}:iam::${data.aws_caller_identity.me.account_id}"
  state = "arn:${local.p}:s3:::${var.state_bucket}"
  gh    = "token.actions.githubusercontent.com"
}

# ---------- the ceiling for any role a cluster pipeline creates ----------
data "aws_iam_policy_document" "boundary" {
  for_each = var.clusters
  statement {
    sid       = "ReadOwnClusterSecretsOnly"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = ["${local.sm}:lab/day12/${each.key}/*"]
  }
}

resource "aws_iam_policy" "boundary" {
  for_each = var.clusters
  name     = "day12-cluster-${each.key}-boundary"
  policy   = data.aws_iam_policy_document.boundary[each.key].json
}

# ---------- WHO can sign in: only this cluster's pipeline ----------
data "aws_iam_policy_document" "trust" {
  for_each = var.clusters
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.gh}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.gh}:sub"
      values   = ["${var.github_sub_prefix}:environment:cluster-${each.key}"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.gh}:ref"
      values   = ["refs/heads/main"]
    }
  }
}

resource "aws_iam_role" "cluster" {
  for_each             = var.clusters
  name                 = "day12-cluster-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.trust[each.key].json
  max_session_duration = 3600
}

# ---------- WHAT it can touch: its own state file and its own things ----------
data "aws_iam_policy_document" "cluster" {
  for_each = var.clusters

  statement {
    sid       = "ListStateBucket"
    actions   = ["s3:ListBucket"]
    resources = [local.state]
  }
  statement {
    sid       = "OwnStateFileOnly"
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = ["${local.state}/day12-live/acct-${each.key}/terraform.tfstate"]
  }
  statement {
    sid       = "OwnLockFileOnly"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${local.state}/day12-live/acct-${each.key}/terraform.tfstate.tflock"]
  }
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

resource "aws_iam_role_policy" "cluster" {
  for_each = var.clusters
  name     = "day12-cluster-${each.key}"
  role     = aws_iam_role.cluster[each.key].id
  policy   = data.aws_iam_policy_document.cluster[each.key].json
}

output "cluster_role_arns" {
  value     = { for k, r in aws_iam_role.cluster : k => r.arn }
  sensitive = true
}
