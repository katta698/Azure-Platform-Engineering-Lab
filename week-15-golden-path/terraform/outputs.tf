output "registry" {
  value = azurerm_container_registry.acr.login_server
}

output "app_url" {
  value       = "https://${azurerm_container_app.app.ingress[0].fqdn}"
  description = "The endpoint an app team gets without asking anyone for it."
}

output "app_name" {
  value = azurerm_container_app.app.name
}

output "github_variables" {
  description = "Three values the workflow needs. None of them is a secret."
  value = {
    AZURE_CLIENT_ID       = azuread_application.ci.client_id
    AZURE_TENANT_ID       = var.tenant_id
    AZURE_SUBSCRIPTION_ID = var.subscription_id
  }
  sensitive = true
}
