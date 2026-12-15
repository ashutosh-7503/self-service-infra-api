variable "name" {
  description = "Full queue name, e.g. payments-dev-orders"
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z0-9_-]{1,76}$", var.name))
    error_message = "Queue name must be 1-76 chars: letters, digits, hyphens, underscores (76 leaves room for the -dlq suffix)."
  }
}

variable "visibility_timeout_seconds" {
  description = "How long a received message stays hidden from other consumers"
  type        = number
  default     = 30

  validation {
    condition     = var.visibility_timeout_seconds >= 0 && var.visibility_timeout_seconds <= 43200
    error_message = "Visibility timeout must be between 0 and 43200 seconds (12 hours)."
  }
}

variable "message_retention_seconds" {
  description = "How long messages are kept"
  type        = number
  default     = 345600

  validation {
    condition     = var.message_retention_seconds >= 60 && var.message_retention_seconds <= 345600
    error_message = "Message retention must be between 60 seconds and 345600 seconds (4 days)."
  }
}

variable "dead_letter_queue" {
  description = "Create a dead-letter queue for messages that keep failing"
  type        = bool
  default     = false
}

variable "max_receive_count" {
  description = "Receives before a message is moved to the dead-letter queue"
  type        = number
  default     = 5

  validation {
    condition     = var.max_receive_count >= 1 && var.max_receive_count <= 1000
    error_message = "max_receive_count must be between 1 and 1000."
  }
}

variable "tags" {
  description = "Tags to apply. Must include owner and cost-center"
  type        = map(string)

  validation {
    condition     = alltrue([for k in ["owner", "cost-center"] : contains(keys(var.tags), k)])
    error_message = "Tags must include 'owner' and 'cost-center'."
  }
}
