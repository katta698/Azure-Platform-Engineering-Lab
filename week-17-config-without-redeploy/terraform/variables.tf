variable "subscription_id" { type = string }
variable "tenant_id" { type = string }

variable "location" {
  type    = string
  default = "southcentralus"
}

variable "config_sku" {
  type    = string
  default = "free"

  description = <<-EOT
    Free, and the reason is the request quota rather than the price.

    Measured from the retail price API 2026-12-12, southcentralus:
      free       0.00 / day
      developer  0.12 / day
      standard   1.20 / day   -- about $36/month, billed for EXISTING
      premium    9.60 / day

    Free allows 1,000 requests per DAY and returns HTTP 429 until midnight
    UTC once that is spent. An app polling for changes every 30 seconds uses
    2,880 a day, so the refresh strategy and the tier are one decision, not
    two. This week reads per request with a short cache and serves a handful
    of requests; a real app would be on developer or standard.
  EOT

  validation {
    condition     = contains(["free", "developer", "standard"], var.config_sku)
    error_message = "premium is 9.60/day and nothing in this lab needs it."
  }
}

variable "app_title" {
  type        = string
  default     = "orders — configured from Azure App Configuration"
  description = "The value the app reads at runtime. Changing it in the portal is the whole point of the week."
}

variable "deployer_object_id" {
  type        = string
  default     = ""
  description = <<-EOT
    The identity running Terraform, which needs DATA-PLANE roles before it can
    write keys or secrets.

    This is not optional plumbing. With local_auth_enabled = false the store
    has no access keys at all, so the provider writes key-values as the
    signed-in Entra identity -- and without App Configuration Data Owner the
    apply fails on the first key, after the store itself was created
    successfully. Key Vault is the same story with RBAC authorization on.

    deploy.sh reads it from `az ad signed-in-user show`.
  EOT
}
