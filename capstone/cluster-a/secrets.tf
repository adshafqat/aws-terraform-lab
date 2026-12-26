data "aws_caller_identity" "me" {}
data "aws_partition" "p" {}

locals {
  sm_base    = "arn:${data.aws_partition.p.partition}:secretsmanager:${data.aws_region.r.region}:${data.aws_caller_identity.me.account_id}:secret"
  sm_via     = "secretsmanager.${data.aws_region.r.region}.amazonaws.com"
  read_scope = "${local.sm_base}:cap/a/read/*"
  push_scope = "${local.sm_base}:cap/a/pushed/*"

  # exactly one namespace + service account per role
  workloads = {
    reader = "system:serviceaccount:vault:eso-reader"
    writer = "system:serviceaccount:vault-init:eso-writer"
  }
}

# ---------- KMS key for this cluster's secrets ----------
data "aws_iam_policy_document" "key" {
  statement {
    sid       = "AccountIamDecides"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:${data.aws_partition.p.partition}:iam::${data.aws_caller_identity.me.account_id}:root"]
    }
  }
}

resource "aws_kms_key" "secrets" {
  description             = "capstone cluster-a secrets"
  enable_key_rotation     = true
  deletion_window_in_days = 7
  policy                  = data.aws_iam_policy_document.key.json
}

resource "aws_kms_alias" "secrets" {
  name          = "alias/cap-a-secrets"
  target_key_id = aws_kms_key.secrets.key_id
}

# ---------- the secret ESO reads (value written from the CLI, never in state) ----------
resource "aws_secretsmanager_secret" "licence" {
  name                    = "cap/a/read/vault-licence"
  kms_key_id              = aws_kms_key.secrets.arn
  recovery_window_in_days = 0 # lab only
}

# ---------- one role per workload, trusted by exactly one SA ----------
data "aws_iam_policy_document" "eso_trust" {
  for_each = local.workloads
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.kind.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.issuer_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.issuer_host}:sub"
      values   = [each.value]
    }
  }
}

resource "aws_iam_role" "eso" {
  for_each             = local.workloads
  name                 = "cap-a-eso-${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.eso_trust[each.key].json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "reader" {
  statement {
    sid       = "ReadOwnPrefix"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = [local.read_scope]
  }
  statement {
    sid       = "DecryptOnlyReadPrefixViaSM"
    actions   = ["kms:Decrypt"]
    resources = [aws_kms_key.secrets.arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = [local.sm_via]
    }
    condition {
      test     = "StringLike"
      variable = "kms:EncryptionContext:SecretARN"
      values   = [local.read_scope]
    }
  }
}

data "aws_iam_policy_document" "writer" {
  statement {
    sid       = "ReadBackAndUpdateOwnPrefix"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret", "secretsmanager:GetResourcePolicy", "secretsmanager:PutSecretValue"]
    resources = [local.push_scope]
  }
  statement {
    sid       = "CreateOnlyWithEsoTag"
    actions   = ["secretsmanager:CreateSecret", "secretsmanager:TagResource"]
    resources = [local.push_scope]
    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/managed-by"
      values   = ["external-secrets"]
    }
    condition {
      test     = "ForAllValues:StringEquals"
      variable = "aws:TagKeys"
      values   = ["managed-by"]
    }
  }
  statement {
    sid       = "DeleteOnlyEsoOwned"
    actions   = ["secretsmanager:DeleteSecret", "secretsmanager:DeleteResourcePolicy"]
    resources = [local.push_scope]
    condition {
      test     = "StringEquals"
      variable = "secretsmanager:ResourceTag/managed-by"
      values   = ["external-secrets"]
    }
  }
  statement {
    sid       = "EncryptViaSM"
    actions   = ["kms:GenerateDataKey", "kms:Decrypt"]
    resources = [aws_kms_key.secrets.arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = [local.sm_via]
    }
  }
}

locals {
  eso_policy = {
    reader = data.aws_iam_policy_document.reader.json
    writer = data.aws_iam_policy_document.writer.json
  }
}

resource "aws_iam_role_policy" "eso" {
  for_each = local.workloads
  name     = "cap-a-eso-${each.key}"
  role     = aws_iam_role.eso[each.key].id
  policy   = local.eso_policy[each.key]
}

resource "aws_iam_role_policies_exclusive" "eso" {
  for_each     = local.workloads
  role_name    = aws_iam_role.eso[each.key].name
  policy_names = [aws_iam_role_policy.eso[each.key].name]
}
