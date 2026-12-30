variable "region" {
  description = "AWS region used for Route 53 API calls."
  type        = string
  default     = "us-east-1"
}

variable "platform_account_id" {
  description = "Expected platform AWS account ID that owns the shared parent hosted zone."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.platform_account_id))
    error_message = "platform_account_id must be a 12-digit AWS account ID."
  }
}

variable "parent_domain_name" {
  description = "Platform-owned Route 53 parent domain that holds tenant namespace delegations."
  type        = string
  default     = "heywegner.com"

  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$", var.parent_domain_name))
    error_message = "parent_domain_name must be a lowercase DNS name without a trailing dot."
  }
}

variable "reserved_labels" {
  description = "Single-label names under the parent domain reserved for platform-owned records and denied to tenant NS delegations."
  type        = set(string)
  default     = ["www", "api", "admin", "mail"]

  validation {
    condition = alltrue([
      for label in var.reserved_labels :
      can(regex("^[a-z0-9_]([a-z0-9_-]*[a-z0-9_])?$", label))
    ])
    error_message = "reserved_labels must contain single lowercase DNS labels."
  }
}

variable "tenants" {
  description = "Tenant ID to workload account registry for tenants that may claim namespaces under the parent domain."
  type = map(object({
    workload_account_id = string
  }))

  validation {
    condition = alltrue([
      for tenant_id, tenant in var.tenants :
      length(tenant_id) <= 48 &&
      can(regex("^[a-z0-9][a-z0-9-]*$", tenant_id)) &&
      can(regex("^[0-9]{12}$", tenant.workload_account_id))
    ])
    error_message = "Each tenant ID must be a lowercase DNS-safe identifier of 48 characters or fewer and each workload_account_id must be a 12-digit AWS account ID."
  }
}
