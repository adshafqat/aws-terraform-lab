locals {
  account = "a"
}

data "aws_iam_user" "me" {
  user_name = "adeel-admin"
}

module "apps" {
  source               = "../../modules/app-secret"
  account              = local.account
  apps                 = ["billing"]
  boundary_arn         = null   # no ceiling yet: milestone 2 switches it on
  reader_principal_arn = data.aws_iam_user.me.arn
}