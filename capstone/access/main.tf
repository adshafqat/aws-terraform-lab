variable "state_bucket" {
  type        = string
  description = "State bucket name; the pipeline sets TF_VAR_state_bucket from the TF_STATE_BUCKET secret"
}

locals {
  gh_owner    = "adshafqat"
  gh_owner_id = "22418900"
  gh_repo     = "aws-terraform-lab"
  gh_repo_id  = "1495131584"
  clusters    = toset(["a"]) # one pipeline role per cluster; add "b" later
}

data "aws_caller_identity" "me" {}
data "aws_partition" "p" {}
data "aws_iam_role" "gh_apply" { name = "gh-apply" }
data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

locals {
  iam = "arn:${data.aws_partition.p.partition}:iam::${data.aws_caller_identity.me.account_id}"
  s3  = "arn:${data.aws_partition.p.partition}:s3:::"
}

# ---------- who may become cap-cluster-<k>: only that cluster's environment, only from main ----------
data "aws_iam_policy_document" "trust" {
  for_each = local.clusters
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${local.gh_owner}@${local.gh_owner_id}/${local.gh_repo}@${local.gh_repo_id}:environment:cluster-${each.key}"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:ref"
      values   = ["refs/heads/main"]
    }
  }
}

resource "aws_iam_role" "cluster" {
  for_each             = local.clusters
  name                 = "cap-cluster-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.trust[each.key].json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "admin" {
  for_each   = local.clusters
  role       = aws_iam_role.cluster[each.key].name
  policy_arn = "arn:${data.aws_partition.p.partition}:iam::aws:policy/AdministratorAccess" # sandbox only; see the critical note
}

# ---------- what it may NEVER do, admin or not ----------
data "aws_iam_policy_document" "guardrails" {
  for_each = local.clusters

  statement {
    sid       = "NeverTouchSecretValues"
    effect    = "Deny"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:PutSecretValue", "secretsmanager:BatchGetSecretValue"]
    resources = ["*"]
  }

  statement {
    sid     = "ObjectsOnlyInOwnStateKeyAndOwnBuckets"
    effect  = "Deny"
    actions = ["s3:GetObject*", "s3:PutObject*", "s3:DeleteObject*"]
    not_resources = [
      "${local.s3}${var.state_bucket}/capstone/cluster-${each.key}/*", # its own state + .tflock
      "${local.s3}atl-cap-${each.key}-*/*",                            # its own buckets (issuer)
    ]
  }

  statement {
    sid    = "HandsOffStateBucketSettings"
    effect = "Deny"
    actions = [
      "s3:DeleteBucket", "s3:PutBucketPolicy", "s3:DeleteBucketPolicy", "s3:PutBucketVersioning",
      "s3:PutLifecycleConfiguration", "s3:PutBucketPublicAccessBlock", "s3:PutEncryptionConfiguration",
    ]
    resources = ["${local.s3}${var.state_bucket}"]
  }

  statement {
    sid     = "HandsOffTheLadder"
    effect  = "Deny"
    actions = ["iam:*"]
    resources = [
      data.aws_iam_role.gh_apply.arn,
      "${local.iam}:role/cap-cluster-*",
      data.aws_iam_openid_connect_provider.github.arn,
    ]
  }
}

resource "aws_iam_role_policy" "guardrails" {
  for_each = local.clusters
  name     = "cap-cluster-${each.key}-guardrails"
  role     = aws_iam_role.cluster[each.key].id
  policy   = data.aws_iam_policy_document.guardrails[each.key].json
}

resource "aws_iam_role_policies_exclusive" "cluster" {
  for_each     = local.clusters
  role_name    = aws_iam_role.cluster[each.key].name
  policy_names = [aws_iam_role_policy.guardrails[each.key].name]
}
