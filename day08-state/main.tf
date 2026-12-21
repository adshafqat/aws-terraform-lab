data "aws_iam_user" "me" { user_name = "adeel-admin" }

resource "aws_secretsmanager_secret" "handmade" {
  name                    = "lab/day08/handmade"
  description             = "made by hand"
  recovery_window_in_days = 30          # what AWS gave it; changed before destroy (step G)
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

resource "aws_iam_role" "day08_handmade_reader" {
  name                 = "day08-handmade-reader"
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "read" {
  statement {
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = [aws_secretsmanager_secret.handmade.arn]   # exact ARN incl. suffix, by reference
  }
}

resource "aws_iam_role_policy" "day08_read" {
  name   = "day08-read"
  role   = aws_iam_role.day08_handmade_reader.id
  policy = data.aws_iam_policy_document.read.json
}