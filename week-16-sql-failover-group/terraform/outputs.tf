# The listener, which is the only host the application ever names. It does not
# change when the roles swap -- that is the week's claim, and figures 04 and 07
# are the two halves of proving it.
output "listener_fqdn" {
  value       = "${azurerm_mssql_failover_group.orders.name}.database.windows.net"
  description = "Read-write listener: a CNAME pointing at whichever server is primary."
}

output "readonly_listener_fqdn" {
  value       = "${azurerm_mssql_failover_group.orders.name}.secondary.database.windows.net"
  description = "Read-only listener. Its own failover is disabled, so it is unreachable while the secondary is."
}

output "primary_server_fqdn" {
  value = azurerm_mssql_server.primary.fully_qualified_domain_name
}

output "partner_server_fqdn" {
  value = azurerm_mssql_server.partner.fully_qualified_domain_name
}

output "failover_group_name" {
  value = azurerm_mssql_failover_group.orders.name
}

output "resource_groups" {
  value       = [azurerm_resource_group.primary.name, azurerm_resource_group.partner.name]
  description = "Both of them. The second is in another region and bills on its own."
}

output "cost_per_hour" {
  value       = "0.803704 for the pair at 2 vCores: 0.438384 southcentralus + 0.365320 northcentralus"
  description = "Rates read from the retail price API 2026-12-06. Compute bills per replica."
}
