variable "subscription_id" { type = string }
variable "tenant_id" { type = string }

variable "location" {
  type    = string
  default = "southcentralus"

  description = "Where the primary logical server lives."
}

variable "partner_location" {
  type    = string
  default = "centralus"

  description = <<-EOT
    Where the geo-secondary lives, and it is not a free choice.

    Microsoft's guidance is to use PAIRED regions: failover groups in a pair
    perform better, and Azure does not update both halves at the same time.
    South Central US pairs with North Central US.

    THIS SUBSCRIPTION CANNOT USE THE PAIR. Measured 2026-12-06: creating a
    logical server in northcentralus is refused with
    `ProvisioningDisabled -- Provisioning is restricted in this region`, and
    the capability API agrees, reporting Hyperscale as `Visible` there
    against `Available` in southcentralus, centralus, westus3 and
    westcentralus. Visible means the tier exists in the region and this
    subscription may not provision it; lifting that is a support request.

    So the secondary runs in centralus. Compute is the same price there as
    in the primary region -- 0.219192 / vCore / hour, read from the retail
    price API on 2026-12-06 -- which makes the pair 0.876768 / hour rather
    than the 0.803704 a northcentralus secondary would have cost.
  EOT
}

variable "sku_name" {
  type    = string
  default = "HS_Gen5_2"

  description = <<-EOT
    Hyperscale, Gen5, 2 vCores -- the Hyperscale minimum.

    Compute is billed PER REPLICA, so this number is paid twice: once by the
    primary and once by the geo-secondary. At 2 vCores that is 0.438384 +
    0.365320 = 0.803704 per hour for the pair.

    Serverless is not the cheaper option here. Serverless Hyperscale Gen5 is
    0.702 / vCore / hour against 0.219192 provisioned; it pays off on an idle
    database, and this week drives a continuous write loop.
  EOT

  validation {
    condition     = can(regex("^HS_Gen5_[12]$", var.sku_name))
    error_message = "This lab caps Hyperscale at 2 vCores, and the week needs Hyperscale."
  }
}

variable "ha_replicas" {
  type    = number
  default = 0

  description = <<-EOT
    High-availability secondary replicas on the PRIMARY, and the default in
    Azure is 1 rather than 0.

    It matters more than it looks: a Hyperscale geo-secondary INHERITS the
    primary's high-availability setting. Leaving the Azure default in place
    would buy four compute replicas for a week that needs two, and the
    second pair would be invisible on the blade this week screenshots.

    0 is the right choice for a lab measuring a REGIONAL failover. It is the
    wrong choice in production, where an HA replica is what makes a local
    failover fast -- the post says so rather than quietly shipping it.
  EOT

  validation {
    condition     = var.ha_replicas >= 0 && var.ha_replicas <= 1
    error_message = "0 for the lab, 1 if you deliberately want the cost of local HA as well."
  }
}

variable "client_ip" {
  type    = string
  default = ""

  description = <<-EOT
    The one public address allowed through both servers' firewalls, set by
    deploy.sh from the machine running the test rather than committed.

    Empty means no firewall rule is created at all, which is the safe
    default for a plan run from anywhere else.
  EOT
}

variable "entra_admin_login" {
  type        = string
  default     = ""
  description = "UPN of the Entra administrator for both servers. Set in terraform.tfvars; it is an account name, so it is never committed."
}

variable "entra_admin_object_id" {
  type        = string
  default     = ""
  description = "Object ID of that administrator. Sourced from terraform.tfvars, which is gitignored."
}
