# The identity the RUNNING app uses to pull its own image.
#
# User-assigned rather than system-assigned, for the reason Microsoft gives
# and week 14 hit directly: the identity must exist and hold AcrPull before
# the thing that uses it is created. A system-assigned identity does not
# exist until its resource does.
resource "azurerm_user_assigned_identity" "app" {
  name                = "id-app-${local.suffix}"
  resource_group_name = azurerm_resource_group.lab.name
  location            = var.location
  tags                = local.tags
}

resource "azurerm_role_assignment" "app_pull" {
  scope                = azurerm_container_registry.acr.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_user_assigned_identity.app.principal_id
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

  # No username, no password, no admin account. The identity above is the
  # whole credential, and it is one Azure mints on demand.
  registry {
    server   = azurerm_container_registry.acr.login_server
    identity = azurerm_user_assigned_identity.app.id
  }

  ingress {
    external_enabled = true
    target_port      = 8080
    transport        = "auto"

    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }

  template {
    min_replicas = 0
    max_replicas = 1

    container {
      name   = "orders"
      image  = var.bootstrap_image
      cpu    = 0.25
      memory = "0.5Gi"
    }
  }

  # THE LINE THAT MAKES THE GOLDEN PATH POSSIBLE.
  #
  # Terraform owns the platform; the pipeline owns what runs on it. Without
  # this, every `terraform apply` would revert the app to the bootstrap image
  # and the two systems would fight over the same field forever. An app team
  # deploying should never need a platform engineer to run anything.
  lifecycle {
    ignore_changes = [template[0].container[0].image]
  }

  depends_on = [azurerm_role_assignment.app_pull]
}
