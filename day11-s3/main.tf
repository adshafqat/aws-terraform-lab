variable "break_lock_out_pipeline" {
  type    = bool
  default = false   # step D2 only, run locally: drops gh-apply from the allow-list
}

data "aws_caller_identity" "me" {}
data "aws_partition" "p" {}
data "aws_region" "r" {}
data "aws_iam_user" "me" { user_name = "adeel-admin" }
data "aws_iam_role" "gh_apply" { name = "gh-apply" }

locals {
  bucket_and_objects = [aws_s3_bucket.registry.arn, "${aws_s3_bucket.registry.arn}/*"]
  allowed_principals = concat(
    [aws_iam_role.registry.arn, data.aws_iam_user.me.arn],
    var.break_lock_out_pipeline ? [] : [data.aws_iam_role.gh_apply.arn]
  )
}

# ---------- KMS key ----------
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

resource "aws_kms_key" "registry" {
  description             = "day11 registry bucket"
  enable_key_rotation     = true
  deletion_window_in_days = 7
  policy                  = data.aws_iam_policy_document.key.json
}

resource "aws_kms_alias" "registry" {
  name          = "alias/day11-registry"
  target_key_id = aws_kms_key.registry.key_id
}

# ---------- bucket ----------
resource "aws_s3_bucket" "registry" {
  bucket_prefix = "atl-day11-registry-"
  force_destroy = true   # lab only: destroy also deletes every version
}

resource "aws_s3_bucket_ownership_controls" "registry" {
  bucket = aws_s3_bucket.registry.id
  rule { object_ownership = "BucketOwnerEnforced" }   # ACLs off
}

resource "aws_s3_bucket_public_access_block" "registry" {
  bucket                  = aws_s3_bucket.registry.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true   # our policy is Deny-only, so it doesn't count as public
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "registry" {
  bucket = aws_s3_bucket.registry.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "registry" {
  bucket = aws_s3_bucket.registry.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.registry.arn
    }
    bucket_key_enabled = true   # far fewer KMS calls (and cost)
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "registry" {
  bucket = aws_s3_bucket.registry.id
  rule {
    id     = "tidy"
    status = "Enabled"
    filter {}   # whole bucket
    noncurrent_version_expiration { noncurrent_days = 30 }
    abort_incomplete_multipart_upload { days_after_initiation = 7 }
  }
  depends_on = [aws_s3_bucket_versioning.registry]
}

# ---------- registry role (the node's instance profile) ----------
data "aws_iam_policy_document" "registry_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
  statement {
    sid     = "LabOnlyLaptopTest"   # never mix a human and a node in one trust at work
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = [data.aws_iam_user.me.arn]
    }
  }
}

resource "aws_iam_role" "registry" {
  name                 = "day11-registry"
  assume_role_policy   = data.aws_iam_policy_document.registry_trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "registry" {
  statement {
    sid       = "ListTheBucket"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.registry.arn]
  }
  statement {
    sid       = "Objects"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.registry.arn}/*"]
  }
  statement {
    sid       = "KmsOnlyViaS3"
    actions   = ["kms:GenerateDataKey", "kms:Decrypt"]
    resources = [aws_kms_key.registry.arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["s3.${data.aws_region.r.region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "registry" {
  name   = "day11-registry"
  role   = aws_iam_role.registry.id
  policy = data.aws_iam_policy_document.registry.json
}

resource "aws_iam_instance_profile" "registry" {
  name = "day11-registry"
  role = aws_iam_role.registry.name
}

# ---------- bucket policy: Deny-only fences ----------
data "aws_iam_policy_document" "bucket" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = local.bucket_and_objects
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
  statement {
    sid       = "DenyEveryoneNotListed"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = local.bucket_and_objects
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "ArnNotEquals"
      variable = "aws:PrincipalArn"   # for a role session this is the ROLE's ARN
      values   = local.allowed_principals
    }
  }
  statement {
    sid       = "RegistryRoleOnlyThroughEndpoint"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = local.bucket_and_objects
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "ArnEquals"
      variable = "aws:PrincipalArn"
      values   = [aws_iam_role.registry.arn]
    }
    condition {
      test     = "StringNotEquals"
      variable = "aws:SourceVpce"   # missing off-VPC → "not equal" → Deny
      values   = [aws_vpc_endpoint.s3.id]
    }
  }
  statement {
    sid       = "UploadsOnlyWithOurKey"
    effect    = "Deny"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.registry.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Null"
      variable = "s3:x-amz-server-side-encryption"   # an encryption header WAS sent…
      values   = ["false"]
    }
    condition {
      test     = "StringNotEqualsIfExists"
      variable = "s3:x-amz-server-side-encryption-aws-kms-key-id"   # …and it doesn't name our key ARN (or names none)
      values   = [aws_kms_key.registry.arn]
    }
  }
}

resource "aws_s3_bucket_policy" "registry" {
  bucket     = aws_s3_bucket.registry.id
  policy     = data.aws_iam_policy_document.bucket.json
  depends_on = [aws_s3_bucket_public_access_block.registry]
}

output "bucket" { value = aws_s3_bucket.registry.bucket }