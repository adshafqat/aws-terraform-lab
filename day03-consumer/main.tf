terraform {
  required_providers { aws = { source = "hashicorp/aws", version = "~> 6.0" } }
}
variable "target_role_arn" { type = string }
variable "external_id" {
  type    = string
  default = "atl-day03-7f3c"
}
variable "duration" {
  type    = string
  default = "15m"
}

provider "aws" {
  region = "eu-west-2"
  assume_role {
    role_arn     = var.target_role_arn
    session_name = "adeel-day03"     # shows up in CloudTrail; at work this should carry the run ID
    external_id  = var.external_id
    duration     = var.duration
  }
}
data "aws_caller_identity" "now" {}
data "aws_ssm_parameter" "cluster" { name = "/lab/day03/cluster-name" }

output "running_as" { value = data.aws_caller_identity.now.arn }
output "cluster"    { value = data.aws_ssm_parameter.cluster.insecure_value }