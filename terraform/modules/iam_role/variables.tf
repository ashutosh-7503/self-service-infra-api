variable "name" {
  description = "Full role name, e.g. payments-dev-invoices-reader"
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z0-9+=,.@_-]{1,64}$", var.name))
    error_message = "Role name must be 1-64 chars: letters, digits and + = , . @ _ -"
  }
}

variable "access" {
  description = "Access preset: read or read-write"
  type        = string

  validation {
    condition     = contains(["read", "read-write"], var.access)
    error_message = "access must be 'read' or 'read-write'."
  }
}

variable "s3_bucket_arns" {
  description = "S3 bucket ARNs this role can access"
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for a in var.s3_bucket_arns : can(regex("^arn:aws:s3:::[a-z0-9.-]{3,63}$", a))])
    error_message = "Each S3 ARN must look like arn:aws:s3:::bucket-name (no wildcards)."
  }
}

variable "sqs_queue_arns" {
  description = "SQS queue ARNs this role can access"
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for a in var.sqs_queue_arns : can(regex("^arn:aws:sqs:[a-z0-9-]+:[0-9]{12}:[a-zA-Z0-9_-]{1,80}$", a))])
    error_message = "Each SQS ARN must look like arn:aws:sqs:region:account-id:queue-name (no wildcards)."
  }
}

variable "trusted_services" {
  description = "AWS services allowed to assume this role"
  type        = list(string)
  default     = ["ecs-tasks.amazonaws.com"]
}

variable "tags" {
  description = "Tags to apply. Must include owner and cost-center"
  type        = map(string)

  validation {
    condition     = alltrue([for k in ["owner", "cost-center"] : contains(keys(var.tags), k)])
    error_message = "Tags must include 'owner' and 'cost-center'."
  }
}

