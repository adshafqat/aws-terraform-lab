# One empty secret per app (value written outside Terraform, never in state)
resource "aws_secretsmanager_secret" "app" {
  for_each                = var.apps
  name                    = "lab/day12/${var.account}/${each.key}"
  description             = "day12 ${each.key} (account ${var.account})"
  recovery_window_in_days = 0 # lab only
}

data "aws_iam_policy_document" "trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = [var.reader_principal_arn]
    }
  }
}

resource "aws_iam_role" "reader" {
  for_each             = var.apps
  name                 = "day12-${var.account}-${each.key}-reader"
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  permissions_boundary = var.boundary_arn # the ceiling; the deployer can't create the role without it
  max_session_duration = 3600
}

data "aws_iam_policy_document" "read" {
  for_each = var.apps
  statement {
    sid       = "ReadOwnSecret"
    actions   = concat(["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"], var.extra_reader_actions)
    resources = [aws_secretsmanager_secret.app[each.key].arn]
  }
}

resource "aws_iam_role_policy" "read" {
  for_each = var.apps
  name     = "read-own-secret"
  role     = aws_iam_role.reader[each.key].id
  policy   = data.aws_iam_policy_document.read[each.key].json
}
