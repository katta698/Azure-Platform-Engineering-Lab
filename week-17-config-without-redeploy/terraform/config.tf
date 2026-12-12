# The settings themselves. Four keys, chosen to show four different things.

# 1. An ordinary value. This is the one figure 06 edits in the portal and
#    figure 07 shows the app serving, on the same revision.
resource "azurerm_app_configuration_key" "title" {
  configuration_store_id = azurerm_app_configuration.config.id
  key                    = "orders:title"
  value                  = var.app_title

  depends_on = [azurerm_role_assignment.deployer_config]
}

# 2 and 3. The SAME key, twice, with different labels. This is the feature
#    that makes App Configuration worth choosing over environment variables:
#    one store serves every environment, and the app asks for the label it
#    belongs to. An app reading label "dev" never sees the prod value, so
#    there is no file to keep in step and nothing to copy between pipelines.
resource "azurerm_app_configuration_key" "title_dev" {
  configuration_store_id = azurerm_app_configuration.config.id
  key                    = "orders:environment-banner"
  label                  = "dev"
  value                  = "DEV — safe to break"

  depends_on = [azurerm_role_assignment.deployer_config]
}

resource "azurerm_app_configuration_key" "title_prod" {
  configuration_store_id = azurerm_app_configuration.config.id
  key                    = "orders:environment-banner"
  label                  = "prod"
  value                  = "PRODUCTION — change nothing by hand"

  depends_on = [azurerm_role_assignment.deployer_config]
}

# 4. The secret, which is not here. `type = "vault"` stores a REFERENCE: a
#    URI pointing at the vault. Read this key and you get the URI, not the
#    password. The app then fetches the value itself, with its own identity
#    and its own role -- which is why removing that role (figure 08) breaks
#    this one setting and nothing else.
resource "azurerm_key_vault_secret" "db_password" {
  name         = "orders-db-password"
  value        = random_password.db.result
  key_vault_id = azurerm_key_vault.kv.id

  depends_on = [azurerm_role_assignment.deployer_secrets]
}

resource "random_password" "db" {
  length  = 32
  special = true
}

resource "azurerm_app_configuration_key" "db_password_ref" {
  configuration_store_id = azurerm_app_configuration.config.id
  key                    = "orders:db-password"
  type                   = "vault"
  vault_key_reference    = azurerm_key_vault_secret.db_password.versionless_id

  depends_on = [azurerm_role_assignment.deployer_config]
}

# A feature flag. Flags live in the same store but in their own namespace and
# their own portal screen, because they are read differently: an app asks
# "is this on?" rather than "what is this set to?".
resource "azurerm_app_configuration_feature" "banner" {
  configuration_store_id = azurerm_app_configuration.config.id
  name                   = "show-environment-banner"
  description            = "Shows the environment banner on the page. Toggled in the portal, read at runtime."
  enabled                = false

  depends_on = [azurerm_role_assignment.deployer_config]
}
