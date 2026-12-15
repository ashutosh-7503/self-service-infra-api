terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "ap-south-1"
}

module "bucket" {
  source = "../../modules/s3_bucket"

  name          = "payments-dev-invoices"
  versioning    = true
  force_destroy = true

  tags = {
    team          = "payments"
    env           = "dev"
    owner         = "ashutosh"
    "cost-center" = "payments"
  }
}

output "bucket" {
  value = module.bucket
}
