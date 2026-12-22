variable "subscription_id" { type = string }
variable "tenant_id" { type = string }

variable "location" {
  type    = string
  default = "southcentralus"
}

variable "retention_days" {
  type    = number
  default = 1

  description = <<-EOT
    The time-based retention period, in days.

    One is the MINIMUM Azure accepts; the maximum is 146,000 days, which is
    400 years. One is chosen here because this policy gets LOCKED, and a
    locked policy cannot be shortened or deleted -- so the retention period
    is also how long the teardown has to wait. At one day the lab's tail is
    one day. At thirty it would be a month of a storage account nobody can
    remove.

    Production picks this from the regulation, not from convenience.
  EOT

  validation {
    condition     = var.retention_days >= 1 && var.retention_days <= 7
    error_message = "This lab locks the policy. Above 7 days the teardown tail stops being a lab."
  }
}

variable "blob_bytes" {
  type    = number
  default = 1024

  description = <<-EOT
    Size of the test blob, in bytes.

    Deliberately tiny. The week is about whether a delete is refused, not
    about throughput, and a blob under an immutability policy is a blob you
    are committing to store for the whole retention period.
  EOT
}

variable "deployer_object_id" {
  type        = string
  default     = ""
  description = <<-EOT
    The identity running Terraform, which needs a DATA-PLANE role before it
    can upload a blob.

    The account has shared access keys disabled, so there is no key to fall
    back on and the provider writes as the signed-in Entra identity. Being
    Owner on the subscription is a control-plane grant and does not carry
    blob read or write -- the apply creates the account and the containers
    successfully, then fails on the first blob.

    deploy.sh reads it from `az ad signed-in-user show`.
  EOT
}
