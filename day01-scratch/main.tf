terraform {
  required_version = ">= 1.11"
  required_providers { aws = { source = "hashicorp/aws", version = "~> 6.0" } }
  backend "s3" {}
}
provider "aws" { region = "eu-west-2" }

resource "aws_ssm_parameter" "hello" {
  name  = "/lab/day01/hello"
  type  = "String"     # standard tier: free
  value = "day01"
}