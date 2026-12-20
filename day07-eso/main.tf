variable "oidc_bucket" {
  type    = string
  default = "atl-day06-oidc-ac58e6"   # same issuer bucket as day 6; sed below swaps the name in
}
variable "k8s" {
  type    = object({ namespace = string, service_account = string })
  default = { namespace = "eso-push", service_account = "eso-writer" }
}

data "aws_caller_identity" "me" {}
data "aws_partition" "p" {}
data "aws_region" "r" {}
data "aws_secretsmanager_secret" "licence" { name = "lab/day05/vault-licence" }
data "aws_kms_key" "day05" { key_id = data.aws_secretsmanager_secret.licence.kms_key_id }

locals {
  issuer_host = "${var.oidc_bucket}.s3.${data.aws_region.r.region}.amazonaws.com"
  sa_sub      = "system:serviceaccount:${var.k8s.namespace}:${var.k8s.service_account}"
  push_scope  = "arn:${data.aws_partition.p.partition}:secretsmanager:${data.aws_region.r.region}:${data.aws_caller_identity.me.account_id}:secret:lab/day07/pushed/*"
  sm_via      = "secretsmanager.${data.aws_region.r.region}.amazonaws.com"
}

# Reuse day 6's provider; don't create a second one for the same URL
data "aws_iam_openid_connect_provider" "kind" {
  url = "https://${local.issuer_host}"
}

# A secret Terraform owns inside the push prefix (break B2). Empty: no value in code or state.
resource "aws_secretsmanager_secret" "tf_owned" {
  name                    = "lab/day07/pushed/tf-owned"
  kms_key_id              = data.aws_kms_key.day05.arn
  recovery_window_in_days = 0
}

data "aws_iam_policy_document" "writer_trust" {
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
      values   = [local.sa_sub]
    }
  }
}

resource "aws_iam_role" "writer" {
  name                 = "day07-eso-writer"
  assume_role_policy   = data.aws_iam_policy_document.writer_trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "writer" {
  statement {
    sid       = "ReadBackOwnPrefixOnly"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = [local.push_scope]
  }
  statement {
    sid       = "WriteValues"
    actions   = ["secretsmanager:PutSecretValue"]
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
    sid       = "DeleteOnlyWhatEsoCreated"
    actions   = ["secretsmanager:DeleteSecret"]
    resources = [local.push_scope]
    condition {
      test     = "StringEquals"
      variable = "secretsmanager:ResourceTag/managed-by"
      values   = ["external-secrets"]
    }
  }
  statement {
    sid       = "KmsOnlyViaSecretsManager"
    actions   = ["kms:GenerateDataKey", "kms:Decrypt"]
    resources = [data.aws_kms_key.day05.arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = [local.sm_via]
    }
  }
  statement {
    sid       = "ManageOwnResourcePolicyOnly"
    actions   = ["secretsmanager:DeleteResourcePolicy"]
    resources = [local.push_scope]
    condition {
      test     = "StringEquals"
      variable = "secretsmanager:ResourceTag/managed-by"
      values   = ["external-secrets"]
    }
  }
}

resource "aws_iam_role_policy" "writer" {
  name   = "day07-eso-write"
  role   = aws_iam_role.writer.id
  policy = data.aws_iam_policy_document.writer.json
}

output "writer_role_arn" {
  value     = aws_iam_role.writer.arn
  sensitive = true
}
