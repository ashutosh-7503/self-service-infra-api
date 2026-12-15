locals {
  s3_actions = {
    read       = ["s3:GetObject", "s3:ListBucket"]
    read-write = ["s3:GetObject", "s3:ListBucket", "s3:PutObject", "s3:DeleteObject"]
  }

  sqs_actions = {
    read       = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:ChangeMessageVisibility", "sqs:GetQueueAttributes", "sqs:GetQueueUrl"]
    read-write = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:ChangeMessageVisibility", "sqs:GetQueueAttributes", "sqs:GetQueueUrl", "sqs:SendMessage"]
  }
}

data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = var.trusted_services
    }
  }
}

data "aws_iam_policy_document" "access" {
  dynamic "statement" {
    for_each = length(var.s3_bucket_arns) > 0 ? [1] : []
    content {
      sid       = "S3Access"
      actions   = local.s3_actions[var.access]
      resources = concat(var.s3_bucket_arns, [for a in var.s3_bucket_arns : "${a}/*"])
    }
  }

  dynamic "statement" {
    for_each = length(var.sqs_queue_arns) > 0 ? [1] : []
    content {
      sid       = "SQSAccess"
      actions   = local.sqs_actions[var.access]
      resources = var.sqs_queue_arns
    }
  }
}

resource "aws_iam_role" "this" {
  name               = var.name
  assume_role_policy = data.aws_iam_policy_document.assume.json
  tags               = var.tags

  lifecycle {
    precondition {
      condition     = length(var.s3_bucket_arns) + length(var.sqs_queue_arns) > 0
      error_message = "Provide at least one S3 bucket ARN or SQS queue ARN."
    }
  }
}

resource "aws_iam_role_policy" "access" {
  name   = "${var.name}-access"
  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.access.json
}
