variable "tenant_id" { type = string }
variable "subscription_id" { type = string }

variable "management_group" {
  type    = string
  default = "mg-katta"

  description = <<-EOT
    Where the guardrail is assigned. Two levels above sub-lab-dev, so nothing
    running in the subscription can remove it, and any future subscription
    inherits it.
  EOT
}

variable "allowed_vm_sizes" {
  type = list(string)
  default = [
    "Standard_B1s", "Standard_B2s", "Standard_B1ms", "Standard_B2ms",
    "Standard_D2als_v6", "Standard_D2als_v7", "Standard_D2s_v5", "Standard_D2s_v6",
  ]
  description = "Every size here is 1-2 vCPU. A lab has never needed more."
}

variable "allowed_postgres_skus" {
  type = list(string)
  default = [
    "Standard_B1ms", "Standard_B2s",
    "Standard_D2ds_v4", "Standard_D2ds_v5", "Standard_D2s_v3",
  ]
  description = <<-EOT
    2 vCores maximum. The dearest PostgreSQL meter in this region is a
    ~96-vCore Memory Optimized server at $76.98/hour; this list is what stops
    a typo reaching it.

    These are ARM `sku.name` values, NOT the `GP_Standard_D2ds_v5` form that
    Terraform and the CLI accept. That form is a convenience which the
    provider splits into sku.name plus sku.tier, so an allowlist written in
    it matches nothing and the policy denies every PostgreSQL server --
    including the small ones it is supposed to permit. Corrected 2026-11-22,
    after it refused week 14's own 2-vCore server.
  EOT
}

variable "max_sql_vcores" {
  type    = number
  default = 2

  description = <<-EOT
    Largest SQL database the lab may create, in vCores, compared against
    ARM's sku.capacity rather than against a SKU name.

    A deny needs a PAIR to be proven: something it refuses and something it
    must let through. Week 16 tests both -- a 4-vCore create is refused and
    its own 2-vCore Hyperscale database is allowed. A policy only ever
    tested with a refusal is indistinguishable from one that denies
    everything, which is exactly what week 14's PostgreSQL guardrail turned
    out to be.
  EOT
}

variable "allowed_sql_sku_names" {
  type = list(string)

  default = [
    # The COMPOSITE names clients actually send. az sql db create and azurerm
    # both put the whole thing in sku.name -- "HS_Gen5_4" -- and ARM splits it
    # into name plus capacity only AFTER policy has evaluated the request.
    "HS_Gen5_1", "HS_Gen5_2",
    "GP_Gen5_1", "GP_Gen5_2",
    "GP_S_Gen5_1", "GP_S_Gen5_2",
    # The BARE family names ARM stores, and that an explicit request may send
    # alongside its own capacity field. Those requests are caught by the
    # capacity half of the rule instead, so these must be allowed here or a
    # legitimate 2-vCore ARM template would be denied.
    "HS_Gen5", "GP_Gen5", "GP_S_Gen5",
  ]

  description = <<-EOT
    Every SKU name a request is allowed to name directly.

    Measured 2026-12-07: a policy matching only `sku.capacity` denies an
    explicit ARM request and lets `az sql db create --capacity 4` straight
    through, because the CLI sends `{"sku":{"name":"HS_Gen5_4"}}` and nothing
    else. Azure Policy cannot read the number out of that string, so the
    composite names have to be listed.

    Adding a tier means adding BOTH spellings.
  EOT
}
