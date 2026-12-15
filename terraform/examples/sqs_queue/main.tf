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

module "queue" {
  source = "../../modules/sqs_queue"

  name                       = "payments-dev-orders"
  visibility_timeout_seconds = 60
  dead_letter_queue          = true

  tags = {
    team          = "payments"
    env           = "dev"
    owner         = "ashutosh"
    "cost-center" = "payments"
  }
}

output "queue" {
  value = module.queue
}
