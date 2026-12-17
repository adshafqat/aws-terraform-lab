variable "gh" {
  type = object({ owner = string, owner_id = string, repo = string, repo_id = string })
  default = {
    owner    = "adshafqat"
    owner_id = "22418900"   # public numbers from step A, not secrets
    repo     = "aws-terraform-lab"
    repo_id  = "1495131584"
  }
}
variable "trust_variant" {
  type    = string
  default = "strict"
  validation {
    condition     = contains(["strict", "no_ref", "wildcard"], var.trust_variant)
    error_message = "trust_variant must be strict, no_ref or wildcard."
  }
}

data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

locals {
  iss      = "token.actions.githubusercontent.com"
  repo_sub = "repo:${var.gh.owner}@${var.gh.owner_id}/${var.gh.repo}@${var.gh.repo_id}"
  sub      = var.trust_variant == "wildcard" ? "${local.repo_sub}:*" : "${local.repo_sub}:environment:probe"
}

resource "aws_iam_role" "probe" {
  name                 = "day04-probe"
  assume_role_policy   = data.aws_iam_policy_document.probe_trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "probe_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.iss}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = var.trust_variant == "wildcard" ? "StringLike" : "StringEquals"
      variable = "${local.iss}:sub"
      values   = [local.sub]
    }
    dynamic "condition" {
      for_each = var.trust_variant == "strict" ? [1] : []
      content {
        test     = "StringEquals"
        variable = "${local.iss}:ref"
        values   = ["refs/heads/main"]
      }
    }
  }
}



output "probe_role_arn" {
  value     = aws_iam_role.probe.arn
  sensitive = true   # contains the account ID; pipeline logs are public
}