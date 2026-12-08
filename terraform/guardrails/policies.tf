# Four deny policies. Each refuses at the API, before anything is created.
# Discipline has failed twice in this lab -- a $6 meter dropped as uncertain in
# week 11, and a reservation total misread as an hourly rate in week 14. These
# do not depend on anyone reading a number correctly.

locals { mg = "/providers/Microsoft.Management/managementGroups/${var.management_group}" }

resource "azurerm_policy_definition" "vm_size" {
  name                = "lab-deny-large-vm-sizes"
  policy_type         = "Custom"
  mode                = "Indexed"
  display_name        = "Lab guardrail: only small VM sizes"
  management_group_id = local.mg

  policy_rule = jsonencode({
    if = {
      allOf = [
        { field = "type", equals = "Microsoft.Compute/virtualMachines" },
        { not = { field = "Microsoft.Compute/virtualMachines/sku.name", in = "[parameters('allowed')]" } }
      ]
    }
    then = { effect = "deny" }
  })

  parameters = jsonencode({
    allowed = { type = "Array", metadata = { displayName = "Allowed VM sizes" } }
  })
}

resource "azurerm_policy_definition" "postgres_sku" {
  name                = "lab-deny-large-postgres"
  policy_type         = "Custom"
  mode                = "Indexed"
  display_name        = "Lab guardrail: only small PostgreSQL SKUs"
  management_group_id = local.mg

  policy_rule = jsonencode({
    if = {
      allOf = [
        { field = "type", equals = "Microsoft.DBforPostgreSQL/flexibleServers" },
        { not = { field = "Microsoft.DBforPostgreSQL/flexibleServers/sku.name", in = "[parameters('allowed')]" } }
      ]
    }
    then = { effect = "deny" }
  })

  parameters = jsonencode({
    allowed = { type = "Array", metadata = { displayName = "Allowed PostgreSQL SKUs" } }
  })
}

# Resource types this lab has never needed and whose entry price is high enough
# that an accident is expensive. Managed HSM is ~$3/hour; Dedicated HSM ~$4.85.
resource "azurerm_policy_definition" "banned_types" {
  name                = "lab-deny-expensive-types"
  policy_type         = "Custom"
  mode                = "Indexed"
  display_name        = "Lab guardrail: resource types the lab never uses"
  management_group_id = local.mg

  policy_rule = jsonencode({
    if = {
      field = "type"
      in = [
        "Microsoft.KeyVault/managedHSMs",
        "Microsoft.HardwareSecurityModules/dedicatedHSMs",
        "Microsoft.ApiManagement/service",
        "Microsoft.Network/expressRouteCircuits",
        "Microsoft.Network/expressRoutePorts",
        "Microsoft.AVS/privateClouds",
        "Microsoft.Sql/managedInstances",
      ]
    }
    then = { effect = "deny" }
  })
}

# A commitment tier is a daily flat charge starting at 100 GB/day. The dearest
# Sentinel tier is $117,990/day -- a real consumption rate, verified, not a
# reservation total.
resource "azurerm_policy_definition" "workspace_sku" {
  name                = "lab-deny-commitment-tiers"
  policy_type         = "Custom"
  mode                = "Indexed"
  display_name        = "Lab guardrail: Log Analytics stays pay-as-you-go"
  management_group_id = local.mg

  policy_rule = jsonencode({
    if = {
      allOf = [
        { field = "type", equals = "Microsoft.OperationalInsights/workspaces" },
        { not = { field = "Microsoft.OperationalInsights/workspaces/sku.name", in = ["PerGB2018", "Free", "Standalone"] } }
      ]
    }
    then = { effect = "deny" }
  })
}

# azurerm 5.x cannot create a custom policy SET at management-group scope --
# the resource has no management_group argument. Four separate assignments do
# the same job.

resource "azurerm_management_group_policy_assignment" "vm_size" {
  name                 = "lab-deny-large-vms"
  display_name         = "Lab guardrail: only small VM sizes"
  management_group_id  = local.mg
  policy_definition_id = azurerm_policy_definition.vm_size.id
  parameters           = jsonencode({ allowed = { value = var.allowed_vm_sizes } })
}

resource "azurerm_management_group_policy_assignment" "postgres_sku" {
  name                 = "lab-deny-large-postgres"
  display_name         = "Lab guardrail: only small PostgreSQL SKUs"
  management_group_id  = local.mg
  policy_definition_id = azurerm_policy_definition.postgres_sku.id
  parameters           = jsonencode({ allowed = { value = var.allowed_postgres_skus } })
}

resource "azurerm_management_group_policy_assignment" "banned_types" {
  name                 = "lab-deny-expensive-types"
  display_name         = "Lab guardrail: resource types the lab never uses"
  management_group_id  = local.mg
  policy_definition_id = azurerm_policy_definition.banned_types.id
}

resource "azurerm_management_group_policy_assignment" "workspace_sku" {
  name                 = "lab-deny-commit-tiers"
  display_name         = "Lab guardrail: Log Analytics stays pay-as-you-go"
  management_group_id  = local.mg
  policy_definition_id = azurerm_policy_definition.workspace_sku.id
}

# Azure SQL Database bills compute PER REPLICA, and a failover group creates a
# second one in another region. Week 16 runs at 0.80/hour for a 2-vCore pair;
# the same pair at 16 vCores would be 6.43/hour, and nothing in the request
# looks different.
#
# It matches BOTH spellings of a SKU, and the reason is in the rule below.
resource "azurerm_policy_definition" "sql_db_capacity" {
  name                = "lab-deny-large-sql-dbs"
  policy_type         = "Custom"
  mode                = "Indexed"
  display_name        = "Lab guardrail: SQL databases stay at or below 2 vCores"
  management_group_id = local.mg

  # TWO shapes, because a policy evaluates the REQUEST and clients do not all
  # write it the same way. Measured 2026-12-07 against a live assignment:
  #
  #   az rest PUT  {"sku":{"name":"HS_Gen5","family":"Gen5","capacity":4}}  DENIED
  #   az sql db create --capacity 4 -> {"sku":{"name":"HS_Gen5_4"}}         ALLOWED
  #
  # The CLI sends only the COMPOSITE name and ARM expands it into name plus
  # capacity after evaluation, so `sku.capacity` is absent at decision time and
  # a rule written against it alone cannot fire. Terraform's azurerm sends the
  # same composite form.
  #
  # This is week 14's lesson inverted. There the allowlist used the composite
  # name while ARM STORES the split form. Here the rule used the split form
  # while clients SEND the composite one. A guardrail has to match the shape of
  # the request, and for Azure SQL there are two of them.
  policy_rule = jsonencode({
    if = {
      allOf = [
        { field = "type", equals = "Microsoft.Sql/servers/databases" },
        {
          anyOf = [
            # the explicit form: ARM templates, az rest, anything that states
            # capacity as its own field
            { field = "Microsoft.Sql/servers/databases/sku.capacity", greater = "[parameters('maxVcores')]" },
            # the composite form: the CLI and azurerm. Nothing in the request
            # says "4", so the only lever is the NAME, and the only sound way
            # to read a name is an allowlist -- policy cannot do arithmetic on
            # a string.
            {
              allOf = [
                { field = "Microsoft.Sql/servers/databases/sku.name", exists = "true" },
                { not = { field = "Microsoft.Sql/servers/databases/sku.name", in = "[parameters('allowedSkuNames')]" } }
              ]
            }
          ]
        }
      ]
    }
    then = { effect = "deny" }
  })

  parameters = jsonencode({
    maxVcores = { type = "Integer", metadata = { displayName = "Maximum vCores per database" } }
    # A defaultValue is MANDATORY here, not a nicety: Azure refuses to add a
    # parameter to an existing definition without one --
    # `InvalidPolicyParameterUpdate: New parameters may be added to a policy
    # only if they have a default value`. Measured 2026-12-07 updating this
    # very definition.
    allowedSkuNames = {
      type         = "Array"
      defaultValue = var.allowed_sql_sku_names
      metadata = {
        displayName = "SKU names a request may name directly"
        description = "Both spellings: the composite names clients send, and the bare family names ARM stores."
      }
    }
  })
}

resource "azurerm_management_group_policy_assignment" "sql_db_capacity" {
  name                 = "lab-deny-large-sql-dbs"
  display_name         = "Lab guardrail: SQL databases stay at or below 2 vCores"
  management_group_id  = local.mg
  policy_definition_id = azurerm_policy_definition.sql_db_capacity.id
  parameters = jsonencode({
    maxVcores       = { value = var.max_sql_vcores }
    allowedSkuNames = { value = var.allowed_sql_sku_names }
  })
}
