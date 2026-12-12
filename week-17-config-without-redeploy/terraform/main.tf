locals {
  suffix = "wk17-dev-scus-001"

  tags = {
    week       = "17"
    env        = "dev"
    managed-by = "terraform"
  }
}

resource "azurerm_resource_group" "lab" {
  name     = "rg-config-${local.suffix}"
  location = var.location
  tags     = local.tags
}

# ── where the settings live ────────────────────────────────────────────────
# local_auth_enabled = false is the whole security posture of this store in
# one line. With it on, App Configuration issues connection strings that carry
# both the endpoint and a key; anyone holding one reads every value. With it
# off there are no keys to leak and every read is an Entra identity with an
# RBAC role.
#
# It also changes how TERRAFORM talks to the store: the provider writes
# key-values over the data plane as the signed-in user, so the role assignment
# below is a hard dependency of every key in config.tf, not a nicety.
resource "azurerm_app_configuration" "config" {
  name                = "appcs-${local.suffix}"
  resource_group_name = azurerm_resource_group.lab.name
  location            = azurerm_resource_group.lab.location
  sku                 = var.config_sku
  local_auth_enabled  = false
  tags                = local.tags
}

# ── where the one real secret lives ────────────────────────────────────────
# A config store is not a secret store. Anyone who can read this store reads
# every value in it as plain text, and there is no per-value permission. Key
# Vault has its own access control, its own audit trail and rotation, so the
# password goes there and App Configuration holds only a pointer to it.
resource "azurerm_key_vault" "kv" {
  name                       = "kv-${replace(local.suffix, "-", "")}"
  resource_group_name        = azurerm_resource_group.lab.name
  location                   = azurerm_resource_group.lab.location
  tenant_id                  = var.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true

  # Seven days is the floor Azure allows. The lab deletes its vaults every
  # week and a 90-day tombstone would block the next run that reuses a name.
  soft_delete_retention_days = 7
  purge_protection_enabled   = false

  tags = local.tags
}

# ── the identity the app runs as ───────────────────────────────────────────
# User-assigned rather than system-assigned, so the role assignments exist
# before the app does. With system-assigned, the principal ID does not exist
# until the app is created, and the first reads race the role assignment --
# week 02 wrote that lesson up on a policy remediation identity.
resource "azurerm_user_assigned_identity" "app" {
  name                = "id-app-${local.suffix}"
  resource_group_name = azurerm_resource_group.lab.name
  location            = azurerm_resource_group.lab.location
  tags                = local.tags
}

# Read the settings. Not write them: an app that can rewrite its own
# configuration is an app that can rewrite its own permissions check.
resource "azurerm_role_assignment" "app_reads_config" {
  scope                = azurerm_app_configuration.config.id
  role_definition_name = "App Configuration Data Reader"
  principal_id         = azurerm_user_assigned_identity.app.principal_id
}

# Read ONE kind of thing from the vault: secret values. Not keys, not
# certificates, not the vault's own configuration. This is the role figure 08
# removes, and the failure it produces is the proof the value was fetched
# rather than stored.
resource "azurerm_role_assignment" "app_reads_secrets" {
  scope                = azurerm_key_vault.kv.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.app.principal_id
}

# ── the deploying identity's data-plane roles ──────────────────────────────
# Control-plane Owner does not grant data-plane access to either service.
# Creating the store and then writing a key are two different permissions,
# and the second one fails with a 403 that names neither.
resource "azurerm_role_assignment" "deployer_config" {
  count                = var.deployer_object_id == "" ? 0 : 1
  scope                = azurerm_app_configuration.config.id
  role_definition_name = "App Configuration Data Owner"
  principal_id         = var.deployer_object_id
}

resource "azurerm_role_assignment" "deployer_secrets" {
  count                = var.deployer_object_id == "" ? 0 : 1
  scope                = azurerm_key_vault.kv.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = var.deployer_object_id
}

# ── where the image lives ──────────────────────────────────────────────────
resource "azurerm_container_registry" "acr" {
  name                = "acr${replace(local.suffix, "-", "")}"
  resource_group_name = azurerm_resource_group.lab.name
  location            = azurerm_resource_group.lab.location
  sku                 = "Basic"
  admin_enabled       = false
  tags                = local.tags
}

resource "azurerm_role_assignment" "app_pulls_image" {
  scope                = azurerm_container_registry.acr.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_user_assigned_identity.app.principal_id
}
