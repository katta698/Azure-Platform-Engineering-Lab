locals {
  suffix = "wk15-dev-scus-001"

  tags = {
    week       = "15"
    env        = "dev"
    managed-by = "terraform"
  }
}

resource "azurerm_resource_group" "lab" {
  name     = "rg-goldenpath-lab-dev-scus-001"
  location = var.location
  tags     = local.tags
}

# ── the registry ───────────────────────────────────────────────────────────
# Basic: 0.1666/day, flat. It bills because it exists, not because anything
# is pushed or pulled -- the only standing charge in the week, and the one
# thing a teardown must not miss.
#
# admin_enabled = false is HALF THE CLAIM, not a hardening detail. The admin
# account is a username and password that can push to the registry, and it
# is the credential every quickstart puts in a pipeline. With it off there
# is no password to leak, and validate.sh proves a login with it is refused.
resource "azurerm_container_registry" "acr" {
  name                = "acrwk15devscus001"
  resource_group_name = azurerm_resource_group.lab.name
  location            = var.location
  sku                 = "Basic"
  admin_enabled       = false
  tags                = local.tags
}

# ── where the app's logs go ────────────────────────────────────────────────
# Week 08's workspace was meant to stay running and is gone, so this week
# creates its own rather than depending on it. Capped, because the whole
# estate's logging bill is one `allLogs` away from a surprise.
resource "azurerm_log_analytics_workspace" "logs" {
  name                = "law-${local.suffix}"
  resource_group_name = azurerm_resource_group.lab.name
  location            = var.location
  sku                 = "PerGB2018"
  retention_in_days   = 30
  daily_quota_gb      = var.daily_quota_gb
  tags                = local.tags
}

# ── the platform an app team consumes ──────────────────────────────────────
# Consumption only. No workload profile, so no Dedicated plan management
# charge: that meter is 0.10/hour -- $72/month -- and Microsoft's billing
# page says a private endpoint on the environment attracts it REGARDLESS of
# plan. Private networking is week 16's subject for that reason as much as
# any other.
resource "azurerm_container_app_environment" "env" {
  name                = "cae-${local.suffix}"
  resource_group_name = azurerm_resource_group.lab.name
  location            = var.location
  # azurerm 5.x refuses log_analytics_workspace_id on its own:
  # "can only be set when logs_destination is set to log-analytics or ''".
  # The pair has to be stated together, and the default is neither.
  #
  # This destination authenticates with the workspace's SHARED KEY, which is
  # why week 08's workspace could never have been used here -- it was built
  # with local authentication disabled, and that made log-analytics
  # impossible rather than merely inadvisable.
  logs_destination           = "log-analytics"
  log_analytics_workspace_id = azurerm_log_analytics_workspace.logs.id
  tags                       = local.tags
}
