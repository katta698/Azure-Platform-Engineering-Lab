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
