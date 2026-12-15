variable "reader_user" {
  type    = string
  default = "adeel-admin"
}

data "aws_iam_user" "me" { user_name = var.reader_user }   # looks up the ARN, so no account ID in code

resource "random_id" "s" { byte_length = 3 }

resource "aws_s3_bucket" "lab" {
  bucket        = "atl-day02-${random_id.s.hex}"
  force_destroy = true        # lab only: lets destroy delete a bucket that still has objects
}

resource "aws_s3_bucket_public_access_block" "lab" {
  bucket                  = aws_s3_bucket.lab.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

locals {
  objects = {
    "reports/q4.txt"             = "q4 numbers"
    "reports/restricted/pay.txt" = "salaries"
    "other/notes.txt"            = "not for the reader"
  }
}

resource "aws_s3_object" "o" {
  for_each = local.objects
  bucket   = aws_s3_bucket.lab.id
  key      = each.key
  content  = each.value
}

# Who may become the role: only your IAM user
data "aws_iam_policy_document" "trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = [data.aws_iam_user.me.arn]
    }
  }
}

resource "aws_iam_role" "reader" {
  name                 = "day02-reader"
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  max_session_duration = 3600
}

# What the role may do
data "aws_iam_policy_document" "reader" {
  statement {
    sid       = "ListReportsPrefixOnly"
    actions   = ["s3:ListBucket"]
    resources = ["${aws_s3_bucket.lab.arn}/*"]                      # bucket ARN, not /*
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["reports/", "reports/*"]
    }
  }
  statement {
    sid       = "ReadReports"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.lab.arn}/reports/*"]       # object ARNs
  }
  statement {
    sid       = "DenyRestricted"
    effect    = "Deny"
    actions   = ["s3:GetObject*"]                            # the family, see attacker line
    resources = ["${aws_s3_bucket.lab.arn}/reports/restricted/*"]
  }
}

resource "aws_iam_role_policy" "reader" {
  name   = "day02-reader-s3"
  role   = aws_iam_role.reader.id
  policy = data.aws_iam_policy_document.reader.json
}

output "bucket"          { value = aws_s3_bucket.lab.id }
output "reader_role_arn" { value = aws_iam_role.reader.arn }