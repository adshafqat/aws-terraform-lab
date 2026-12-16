variable "operator_user" {
  type    = string
  default = "adeel-admin"
}
variable "external_id" {
  type    = string
  default = "atl-day03-7f3c"   # not a secret by design; it's an anti-confused-deputy token
}
variable "trust_mode" {
  type    = string
  default = "direct"
  validation {
    condition     = contains(["direct", "account"], var.trust_mode)
    error_message = "trust_mode must be direct or account."
  }
}

data "aws_caller_identity" "me" {}
data "aws_partition" "p" {}
data "aws_iam_user" "op" { user_name = var.operator_user }

# ---------- 1. "pipeline" role (office: the CI base role) ----------
# -- Each role has a trust and policy

# -- day03-pipeline Role
resource "aws_iam_role" "pipeline" {
  name               = "day03-pipeline"
  assume_role_policy = data.aws_iam_policy_document.pipeline_trust.json
}

# -- day03-pipeline Role trust. It trusts a user adeel-admin to assume role
data "aws_iam_policy_document" "pipeline_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = [data.aws_iam_user.op.arn]
    }
  }
}

# -- day03-pipeline Role policy. The policy allows target to assume role
resource "aws_iam_role_policy" "pipeline" {
  name   = "day03-pipeline-hop"
  role   = aws_iam_role.pipeline.id
  policy = data.aws_iam_policy_document.pipeline_perms.json
}


data "aws_iam_policy_document" "pipeline_perms" {
  statement {
    sid       = "HopToTargetOnly"
    actions   = ["sts:AssumeRole"]
    resources = [aws_iam_role.target.arn]
  }
}


# ---------- 2. "target" role (office: the role in each cluster account) ----------
locals {
  account_root     = "arn:${data.aws_partition.p.partition}:iam::${data.aws_caller_identity.me.account_id}:root"
  target_principal = var.trust_mode == "direct" ? aws_iam_role.pipeline.arn : local.account_root
}

resource "aws_iam_role" "target" {
  name                 = "day03-target"
  assume_role_policy   = data.aws_iam_policy_document.target_trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "target_trust" {
  statement {
    sid     = "PipelineOnly"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = [local.target_principal]
    }
    condition {
      test     = "StringEquals"
      variable = "sts:ExternalId"
      values   = [var.external_id]
    }
    dynamic "condition" {
      for_each = var.trust_mode == "account" ? [1] : []
      content {
        test     = "ArnEquals"
        variable = "aws:PrincipalArn"
        values   = [aws_iam_role.pipeline.arn]
      }
    }
  }
}

resource "aws_iam_role_policy" "target" {
  name   = "day03-target-ssm"
  role   = aws_iam_role.target.id
  policy = data.aws_iam_policy_document.target_perms.json
}

data "aws_iam_policy_document" "target_perms" {
  statement {
    actions   = ["ssm:GetParameter"]
    resources = [aws_ssm_parameter.cluster.arn]
  }
}

resource "aws_ssm_parameter" "cluster" {
  name  = "/lab/day03/cluster-name"
  type  = "String"
  value = "sandbox-a"
}



output "pipeline_role_arn" { value = aws_iam_role.pipeline.arn }
output "target_role_arn"   { value = aws_iam_role.target.arn }