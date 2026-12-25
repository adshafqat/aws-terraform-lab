locals {
  account = "b"
}

variable "boundary_enabled" {
  type    = bool
  default = true # milestone 3 break only
}

data "aws_caller_identity" "me" {}
data "aws_partition" "p" {}

locals {
  iam = "arn:${data.aws_partition.p.partition}:iam::${data.aws_caller_identity.me.account_id}"
}

module "apps" {
  source               = "../../modules/app-secret"
  account              = local.account
  apps                 = ["billing"]
  boundary_arn         = var.boundary_enabled ? "${local.iam}:policy/day12-cluster-${local.account}-boundary" : null
  reader_principal_arn = "${local.iam}:user/adeel-admin"
}