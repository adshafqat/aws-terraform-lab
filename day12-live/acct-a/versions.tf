terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
  backend "s3" {}   # own state file: day12-live/acct-a/terraform.tfstate
}

provider "aws" {
  region = "eu-west-2"
  default_tags { tags = { lab = "day12" } }
}