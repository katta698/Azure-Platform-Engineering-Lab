output "storage_account" {
  value = azurerm_storage_account.sa.name
}

output "resource_group" {
  value = azurerm_resource_group.lab.name
}

output "locked_container_id" {
  description = "ARM id of the container whose policy gets locked by hand. validate.sh needs it."
  value       = azurerm_storage_container.c["locked"].id
}

output "retention_days" {
  description = "Also how long the teardown has to wait once the policy is locked."
  value       = var.retention_days
}

output "cost_note" {
  value = "Storage is 0.0184/GB/month LRS hot, first 50 TB and this lab stores kilobytes. The expensive accident is a tier minimum: archive 180 days, cold 90, cool 30, charged in full even if the blob is deleted the next day."
}
