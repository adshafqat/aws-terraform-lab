locals {
  account = "b"
}

variable "boundary_enabled" {
  type    = bool
  default = true # milestone 3 break only
}


data "aws_iam_user" "me" {
  user_name = "adeel-admin"
}

data "aws_partition" "p" {}
data "aws_caller_identity" "me" {}

locals {
  iam = "arn:${data.aws_partition.p.partition}:iam::${data.aws_caller_identity.me.account_id}"
}


module "apps" {
  source               = "../../modules/app-secret"
  account              = local.account
  apps                 = ["search"]
  boundary_arn         = null   # no ceiling yet: milestone 2 switches it on
  reader_principal_arn = data.aws_iam_user.me.arn
}

