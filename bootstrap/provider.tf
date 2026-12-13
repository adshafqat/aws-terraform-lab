provider "aws" {
  region = "eu-west-2"
  # no profile/keys here: credentials come from the environment, so the same code runs in CI
  default_tags {
    tags = { project = "aws-terraform-lab", managed_by = "terraform" }
  }
}