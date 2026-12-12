output "app_url" {
  value = "https://${azurerm_container_app.app.ingress[0].fqdn}"
}

output "config_endpoint" {
  value       = azurerm_app_configuration.config.endpoint
  description = "A URL, not a credential. Reading it needs an Entra identity with a role."
}

output "registry" {
  value = azurerm_container_registry.acr.login_server
}

output "app_identity_principal_id" {
  value       = azurerm_user_assigned_identity.app.principal_id
  description = "Figure 08 removes this principal's Key Vault role and shows the failure."
}

output "vault_name" {
  value = azurerm_key_vault.kv.name
}

output "config_store_name" {
  value = azurerm_app_configuration.config.name
}

output "cost_note" {
  value = "App Configuration free: 0.00/day. The registry is 0.1666/day and is the only thing here that bills for existing."
}
