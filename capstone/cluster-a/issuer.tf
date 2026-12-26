data "aws_region" "r" {}

locals {
  issuer_bucket = "atl-cap-a-oidc-95c807" # fixed once in ~/.capstone.env; never regenerate on a rebuild
  issuer_host   = "${local.issuer_bucket}.s3.${data.aws_region.r.region}.amazonaws.com"
}

resource "aws_s3_bucket" "issuer" {
  bucket        = local.issuer_bucket
  force_destroy = true # lab only
}

resource "aws_s3_bucket_ownership_controls" "issuer" {
  bucket = aws_s3_bucket.issuer.id
  rule { object_ownership = "BucketOwnerEnforced" }
}

resource "aws_s3_bucket_public_access_block" "issuer" {
  bucket                  = aws_s3_bucket.issuer.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = false # the two issuer docs must be world-readable: STS fetches them
  restrict_public_buckets = false
}

resource "aws_s3_object" "discovery" {
  bucket       = aws_s3_bucket.issuer.id
  key          = ".well-known/openid-configuration"
  source       = "${path.module}/oidc/openid-configuration.json"
  source_hash  = filemd5("${path.module}/oidc/openid-configuration.json")
  content_type = "application/json"
}

resource "aws_s3_object" "jwks" {
  bucket       = aws_s3_bucket.issuer.id
  key          = "keys.json"
  source       = "${path.module}/oidc/keys.json"
  source_hash  = filemd5("${path.module}/oidc/keys.json")
  content_type = "application/json"
}

data "aws_iam_policy_document" "issuer_public" {
  statement {
    sid = "PublicReadIssuerDocsOnly"
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    actions = ["s3:GetObject"]
    resources = [
      "${aws_s3_bucket.issuer.arn}/.well-known/openid-configuration",
      "${aws_s3_bucket.issuer.arn}/keys.json",
    ]
  }
}

resource "aws_s3_bucket_policy" "issuer" {
  bucket     = aws_s3_bucket.issuer.id
  policy     = data.aws_iam_policy_document.issuer_public.json
  depends_on = [aws_s3_bucket_public_access_block.issuer]
}

resource "aws_iam_openid_connect_provider" "kind" {
  url            = "https://${local.issuer_host}"
  client_id_list = ["sts.amazonaws.com"] # thumbprint_list is optional now; IAM fetches it
  depends_on     = [aws_s3_object.discovery, aws_s3_object.jwks, aws_s3_bucket_policy.issuer]
}
