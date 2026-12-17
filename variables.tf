variable "account_id" {
  description = "The only AWS account this may be deployed to. Terraform stops if you are signed in to another one."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be 12 digits."
  }
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "us-east-1"
}

variable "budget_email" {
  description = "Who gets the monthly cost alert."
  type        = string

  validation {
    condition     = can(regex("^[^@ ]+@[^@ ]+\\.[^@ ]+$", var.budget_email))
    error_message = "budget_email must be an email address."
  }
}

variable "monthly_budget_usd" {
  description = "Monthly budget for the account, in US dollars."
  type        = number
  default     = 35
}

variable "traffic_enabled" {
  description = "Set to false to stop the load generator and the report."
  type        = bool
  default     = true
}

# Mandatory tags. Every resource that supports tags gets all of them.

variable "env" {
  description = "Tag env."
  type        = string
  default     = "prod"

  validation {
    condition     = contains(["prod", "stage", "dev", "sandbox"], var.env)
    error_message = "env must be prod, stage, dev or sandbox."
  }
}

variable "owner" {
  description = "Tag owner: a username, team name or team email."
  type        = string
  default     = "ankith"

  validation {
    condition     = length(trimspace(var.owner)) > 0
    error_message = "owner must not be empty."
  }
}

variable "product" {
  description = "Tag product, also the start of every resource name. Must be different for each architecture."
  type        = string
  default     = "bookings-api"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}$", var.product))
    error_message = "product must be 3 to 31 lower-case letters, digits or hyphens, starting with a letter."
  }
}

variable "cost_center" {
  description = "Tag cost-center: finance department or budget code."
  type        = string
  default     = "cc-101"

  validation {
    condition     = length(trimspace(var.cost_center)) > 0
    error_message = "cost_center must not be empty."
  }
}

variable "backup" {
  description = "Tag backup."
  type        = bool
  default     = false
}

variable "auto_stop" {
  description = "Tag auto-stop, for non-production off-hours."
  type        = bool
  default     = false
}

variable "expiration_date" {
  description = "Tag expiration-date: YYYY-MM-DD or never."
  type        = string
  default     = "never"

  validation {
    condition     = var.expiration_date == "never" || (can(regex("^[0-9]{4}-[0-9]{2}-[0-9]{2}$", var.expiration_date)) && can(formatdate("YYYY", "${var.expiration_date}T00:00:00Z")))
    error_message = "expiration_date must be a date like 2027-03-31, or never."
  }
}

locals {
  tags = {
    env             = var.env
    owner           = var.owner
    product         = var.product
    cost-center     = var.cost_center
    backup          = tostring(var.backup)
    managed-by      = "terraform"
    auto-stop       = tostring(var.auto_stop)
    expiration-date = var.expiration_date
  }
}
