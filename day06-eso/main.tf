variable "oidc_bucket" {
  type    = string
  default = "atl-day06-oidc-ac58e6"   # the sed in "Run it" swaps in your name (public anyway: it's the issuer URL)
}
variable "k8s" {
  type    = object({ namespace = string, service_account = string })
  default = { namespace = "eso-demo", service_account = "eso-reader" }
}

data "aws_caller_identity" "me" {}
data "aws_partition" "p" {}
data "aws_region" "r" {}

# Reuse day 5: look the secret and its key up, never hard-code them
data "aws_secretsmanager_secret" "licence" { name = "lab/day05/vault-licence" }
data "aws_kms_key" "day05" { key_id = data.aws_secretsmanager_secret.licence.kms_key_id }

locals {
  issuer_host = "${var.oidc_bucket}.s3.${data.aws_region.r.region}.amazonaws.com"
  docs = {
    ".well-known/openid-configuration" = "oidc/openid-configuration.json"
    "keys.json"                        = "oidc/keys.json"
  }
  sa_sub      = "system:serviceaccount:${var.k8s.namespace}:${var.k8s.service_account}"
  day05_scope = "arn:${data.aws_partition.p.partition}:secretsmanager:${data.aws_region.r.region}:${data.aws_caller_identity.me.account_id}:secret:lab/day05/*"
}

# ---- issuer bucket: public read on two objects only ----
resource "aws_s3_bucket" "oidc" {
  bucket        = var.oidc_bucket
  force_destroy = true
}
resource "aws_s3_bucket_ownership_controls" "oidc" {
  bucket = aws_s3_bucket.oidc.id
  rule { object_ownership = "BucketOwnerEnforced" }
}
resource "aws_s3_bucket_public_access_block" "oidc" {
  bucket                  = aws_s3_bucket.oidc.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = false   # we need one public policy…
  restrict_public_buckets = false   # …that anonymous STS fetches can use
}
resource "aws_s3_object" "doc" {
  for_each     = local.docs
  bucket       = aws_s3_bucket.oidc.id
  key          = each.key
  source       = "${path.module}/${each.value}"
  source_hash  = filemd5("${path.module}/${each.value}")
  content_type = "application/json"
}
data "aws_iam_policy_document" "oidc_bucket" {
  statement {
    sid       = "PublicReadTwoDocsOnly"
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    actions   = ["s3:GetObject"]
    resources = [for k in keys(local.docs) : "${aws_s3_bucket.oidc.arn}/${k}"]
  }
  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.oidc.arn, "${aws_s3_bucket.oidc.arn}/*"]
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}
resource "aws_s3_bucket_policy" "oidc" {
  bucket     = aws_s3_bucket.oidc.id
  policy     = data.aws_iam_policy_document.oidc_bucket.json
  depends_on = [aws_s3_bucket_public_access_block.oidc]
}
resource "aws_iam_openid_connect_provider" "kind" {
  url            = "https://${local.issuer_host}"
  client_id_list = ["sts.amazonaws.com"]
  depends_on     = [aws_s3_object.doc, aws_s3_bucket_policy.oidc]
}

# ---- the ESO role: lock 1 (trust) + locks 2 and 3 (permissions) ----
data "aws_iam_policy_document" "eso_trust" {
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
      values   = [local.sa_sub]
    }
  }
}
resource "aws_iam_role" "eso" {
  name                 = "day06-eso-reader"
  assume_role_policy   = data.aws_iam_policy_document.eso_trust.json
  max_session_duration = 3600
}
data "aws_iam_policy_document" "eso_read" {
  statement {
    sid       = "ReadDay05Only"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = [local.day05_scope]
  }
  statement {
    sid       = "DecryptOnlyViaSecretsManager"
    actions   = ["kms:Decrypt"]
    resources = [data.aws_kms_key.day05.arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["secretsmanager.${data.aws_region.r.region}.amazonaws.com"]
    }
  }
}
resource "aws_iam_role_policy" "eso" {
  name   = "day06-eso-read"
  role   = aws_iam_role.eso.id
  policy = data.aws_iam_policy_document.eso_read.json
}

output "eso_role_arn" {
  value     = aws_iam_role.eso.arn
  sensitive = true   # account ID; public logs
}