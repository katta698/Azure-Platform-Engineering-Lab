# ── where the app runs ─────────────────────────────────────────────────────
# Consumption only. A dedicated workload profile is 0.10/hour -- $72/month --
# and week 15 measured that a private endpoint on the environment attracts the
# same charge regardless of plan.
#
# No Log Analytics workspace this week. Week 15 wired one up and it cost
# nothing, but it is a second thing to explain and this week already has
# four services in it.
resource "azurerm_container_app_environment" "env" {
  name                = "cae-${local.suffix}"
  resource_group_name = azurerm_resource_group.lab.name
  location            = azurerm_resource_group.lab.location
  tags                = local.tags
}

resource "azurerm_container_app" "app" {
  name                         = "ca-orders-${local.suffix}"
  resource_group_name          = azurerm_resource_group.lab.name
  container_app_environment_id = azurerm_container_app_environment.env.id
  revision_mode                = "Single"
  tags                         = local.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.app.id]
  }

  registry {
    server   = azurerm_container_registry.acr.login_server
    identity = azurerm_user_assigned_identity.app.id
  }

  template {
    container {
      name   = "orders"
      image  = "${azurerm_container_registry.acr.login_server}/orders:bootstrap"
      cpu    = 0.25
      memory = "0.5Gi"

      # The ONLY configuration the image carries: where to look, and who to
      # be. Everything the app actually displays comes from App Configuration
      # at runtime. Neither of these is a secret -- an endpoint is a URL, and
      # a client ID grants nothing without the identity behind it.
      env {
        name  = "APPCONFIG_ENDPOINT"
        value = azurerm_app_configuration.config.endpoint
      }
      env {
        name  = "AZURE_CLIENT_ID"
        value = azurerm_user_assigned_identity.app.client_id
      }
      env {
        name  = "CONFIG_LABEL"
        value = "dev"
      }
    }

    min_replicas = 0
    max_replicas = 1
  }

  ingress {
    external_enabled = true
    target_port      = 8080
    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  # The platform owns the shell, the pipeline owns the image -- week 15's
  # lesson. Without this, every apply would revert the app to the bootstrap
  # tag and the two systems would fight over one field forever.
  lifecycle {
    ignore_changes = [template[0].container[0].image]
  }

  depends_on = [azurerm_role_assignment.app_pulls_image]
}
