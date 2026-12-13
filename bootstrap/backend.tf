terraform {
  backend "s3" {
    bucket       = "atl-tfstate-194a8a19"
    key          = "bootstrap/terraform.tfstate"
    region       = "eu-west-2"
    use_lockfile = true
    encrypt      = true
  }
}