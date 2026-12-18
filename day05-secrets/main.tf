data "aws_caller_identity" "me" {}
data "aws_region" "now" {}
data "aws_partition" "p" {}
data "aws_iam_user" "me" { user_name = "adeel-admin" }

locals {
  acct   = data.aws_caller_identity.me.account_id
  region = data.aws_region.now.region
  # every secret whose name starts with lab/day05/ (the * also covers the random suffix)
  day05_secrets = "arn:${data.aws_partition.p.partition}:secretsmanager:${local.region}:${local.acct}:secret:lab/day05/*"

  access = {
    reader = { sm = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"], kms = ["kms:GenerateDataKey"] }
    writer = { sm = ["secretsmanager:PutSecretValue", "secretsmanager:DescribeSecret"], kms = ["kms:GenerateDataKey"] }
  }
}

# ---------- 1. the KMS key the secrets are encrypted with ----------
resource "aws_kms_key" "secrets" {
  description             = "day05 Secrets Manager key"
  deletion_window_in_days = 7
  enable_key_rotation     = true
  policy                  = data.aws_iam_policy_document.key.json
}
resource "aws_kms_alias" "secrets" {
  name          = "alias/lab-day05-secrets"
  target_key_id = aws_kms_key.secrets.key_id
}
data "aws_iam_policy_document" "key" {
  statement {
    sid       = "AccountIamDecides"
    principals {
      type        = "AWS"
      identifiers = ["arn:${data.aws_partition.p.partition}:iam::${local.acct}:root"]
    }
    actions   = ["kms:*"]
    resources = ["*"]
  }
}
# ---------- 2. two empty secrets: one in scope, one as a control ----------
resource "aws_secretsmanager_secret" "s" {
  for_each                = toset(["lab/day05/vault-licence", "lab/other/db-password"])
  name                    = each.key
  kms_key_id              = aws_kms_key.secrets.arn
  recovery_window_in_days = 0   # lab only: delete immediately on destroy
}

# ---------- 3. reader and writer roles ----------

resource "aws_iam_role" "r" {
  for_each             = local.access
  name                 = "day05-secret-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = [data.aws_iam_user.me.arn]
    }
  }
}

resource "aws_iam_role_policy" "r" {
  for_each = local.access
  name     = "day05-secret-${each.key}"
  role     = aws_iam_role.r[each.key].id
  policy   = data.aws_iam_policy_document.perms[each.key].json
}

data "aws_iam_policy_document" "perms" {
  for_each = local.access
  statement {
    sid       = "SecretsUnderLabDay05"
    actions   = each.value.sm
    resources = [local.day05_secrets]
  }
  statement {
    sid       = "KeyOnlyViaSecretsManager"
    actions   = each.value.kms
    resources = [aws_kms_key.secrets.arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["secretsmanager.${local.region}.amazonaws.com"]
    }
  }
}
