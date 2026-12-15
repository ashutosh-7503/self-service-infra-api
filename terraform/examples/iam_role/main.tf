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

locals {
  tags = {
    team          = "payments"
    env           = "dev"
    owner         = "ashutosh"
    "cost-center" = "payments"
  }
}

module "bucket" {
  source = "../../modules/s3_bucket"

  name          = "payments-dev-reports"
  force_destroy = true
  tags          = local.tags
}

module "queue" {
  source = "../../modules/sqs_queue"

  name = "payments-dev-events"
  tags = local.tags
}

module "role" {
  source = "../../modules/iam_role"

  name           = "payments-dev-worker"
  access         = "read-write"
  s3_bucket_arns = [module.bucket.arn]
  sqs_queue_arns = [module.queue.arn]
  tags           = local.tags
}

output "role" {
  value = module.role
}
