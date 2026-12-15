variable "name" {
  description = "Full bucket name"
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$", var.name))
    error_message = "Bucket name must be 3-63 chars: lowercase letters, digits, hyphens; must start and end with a letter or digit."
  }
}

variable "versioning" {
  description = "Enable object versioning"
  type        = bool
  default     = false
}

variable "force_destroy" {
  description = "Allow destroying the bucket even if it still has objects"
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags to apply. Must include owner and cost-center"
  type        = map(string)

  validation {
    condition     = alltrue([for k in ["owner", "cost-center"] : contains(keys(var.tags), k)])
    error_message = "Tags must include 'owner' and 'cost-center'."
  }
}
