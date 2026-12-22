variable "oidc_bucket" {
  type    = string
  default = "atl-day06-oidc-ac58e6"   # sed below swaps in ac58e6 (public anyway: it's the issuer URL)
}

variable "teams" {
  type = map(object({ namespace = string }))
  default = {
    team-a = { namespace = "team-a" }
    team-b = { namespace = "team-b" }
  }
}

variable "break_wide_prefix" {
  type    = bool
  default = false   # B1 only: true widens every team's Secrets Manager scope to lab/day09/*
}

data "aws_caller_identity" "me" {}
data "aws_partition" "p" {}
data "aws_region" "r" {}
data "aws_secretsmanager_secret" "licence" { name = "lab/day05/vault-licence" }
data "aws_kms_key" "day05" { key_id = data.aws_secretsmanager_secret.licence.kms_key_id }

locals {
  issuer_host = "${var.oidc_bucket}.s3.${data.aws_region.r.region}.amazonaws.com"
  sm_base     = "arn:${data.aws_partition.p.partition}:secretsmanager:${data.aws_region.r.region}:${data.aws_caller_identity.me.account_id}:secret"
  sm_via      = "secretsmanager.${data.aws_region.r.region}.amazonaws.com"
  own_scope   = { for t, _ in var.teams : t => "${local.sm_base}:lab/day09/${t}/*" }
}

# Day 6's provider, looked up (one provider per URL)
data "aws_iam_openid_connect_provider" "kind" {
  url = "https://${local.issuer_host}"
}

# One empty secret per team; values written from the CLI, so never in state
resource "aws_secretsmanager_secret" "team" {
  for_each                = var.teams
  name                    = "lab/day09/${each.key}/db-password"
  kms_key_id              = data.aws_kms_key.day05.arn   # ONE shared key for all teams, on purpose
  recovery_window_in_days = 0
}

data "aws_iam_policy_document" "trust" {
  for_each = var.teams
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.kind.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.issuer_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.issuer_host}:sub"
      values   = ["system:serviceaccount:${each.value.namespace}:eso"]
    }
  }
}

resource "aws_iam_role" "team" {
  for_each             = var.teams
  name                 = "day09-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.trust[each.key].json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "read" {
  for_each = var.teams
  statement {
    sid       = "ReadOwnPrefixOnly"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = [var.break_wide_prefix ? "${local.sm_base}:lab/day09/*" : local.own_scope[each.key]]
  }
  statement {
    sid       = "DecryptOwnSecretsOnly"
    actions   = ["kms:Decrypt"]
    resources = [data.aws_kms_key.day05.arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = [local.sm_via]
    }
    condition {
      test     = "StringLike"
      variable = "kms:EncryptionContext:SecretARN"
      values   = [local.own_scope[each.key]]   # NOT widened by break_wide_prefix: this is lock 3
    }
  }
}

resource "aws_iam_role_policy" "team" {
  for_each = var.teams
  name     = "day09-${each.key}-read"
  role     = aws_iam_role.team[each.key].id
  policy   = data.aws_iam_policy_document.read[each.key].json
}

# Day 8: these inline policies and no others
resource "aws_iam_role_policies_exclusive" "team" {
  for_each     = var.teams
  role_name    = aws_iam_role.team[each.key].name
  policy_names = [aws_iam_role_policy.team[each.key].name]
}

output "team_role_arns" {
  value     = { for t, r in aws_iam_role.team : t => r.arn }
  sensitive = true
}
