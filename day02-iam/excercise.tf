resource "aws_iam_role" "day02-writer" {
  name                 = "day02-writer"
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "day02-writer" {
  name   = "day02-writer-s3"
  role   = aws_iam_role.day02-writer.id
  policy = data.aws_iam_policy_document.day02-writer.json
}

# What the role may do
data "aws_iam_policy_document" "day02-writer" {
  statement {
    sid       = "ReadUpload"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.lab.arn]                      
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["uploads/","uploads/*"]
    }
  }
  statement {
    sid       = "GetUpload"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.lab.arn}/uploads/*"]      
  }
  statement {
    sid       = "PutUpload"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.lab.arn}/uploads/*"]      
  }

  statement {
    sid       = "DenyAnyDelete"
    effect    = "Deny"
    actions   = ["s3:DeleteObject*"]                    # matches DeleteObject, DeleteObjectVersion and DeleteObjectTagging. DeleteObjectVersion
    resources = ["${aws_s3_bucket.lab.arn}/*"]         
  }
}