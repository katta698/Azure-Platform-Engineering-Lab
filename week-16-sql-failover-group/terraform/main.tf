locals {
  suffix         = "wk16-dev-scus-001"
  partner_suffix = "wk16-dev-ncus-001"

  tags = {
    week       = "16"
    env        = "dev"
    managed-by = "terraform"
  }
}

# Two resource groups, in two regions, because a failover group's secondary
# cannot live in the primary's region. The second one is the teardown risk of
# the week: it holds a compute replica billing 0.365/hour in a region nothing
# else in this lab uses, so a cleanup that counts only southcentralus would
# report success over it.
resource "azurerm_resource_group" "primary" {
  name     = "rg-sql-${local.suffix}"
  location = var.location
  tags     = local.tags
}

resource "azurerm_resource_group" "partner" {
  name     = "rg-sql-${local.partner_suffix}"
  location = var.partner_location
  tags     = local.tags
}

# ── the two logical servers ────────────────────────────────────────────────
# A logical server is not a machine. It is an endpoint, a firewall, an
# authentication configuration and a name in database.windows.net; the
# database is what has compute. That distinction is why a failover group can
# move a database between two servers without the application learning a new
# host.
#
# administrator_login is omitted on both. With azuread_authentication_only the
# SQL login is not created at all, so there is no password to rotate, no
# password to keep in step across two regions, and nothing for a promoted
# secondary to inherit. Week 14 made the same choice on PostgreSQL.
resource "azurerm_mssql_server" "primary" {
  name                          = "sql-${local.suffix}"
  resource_group_name           = azurerm_resource_group.primary.name
  location                      = azurerm_resource_group.primary.location
  version                       = "12.0"
  minimum_tls_version           = "1.2"
  public_network_access_enabled = true

  azuread_administrator {
    login_username              = var.entra_admin_login
    object_id                   = var.entra_admin_object_id
    tenant_id                   = var.tenant_id
    azuread_authentication_only = true
  }

  tags = local.tags
}

resource "azurerm_mssql_server" "partner" {
  name                          = "sql-${local.partner_suffix}"
  resource_group_name           = azurerm_resource_group.partner.name
  location                      = azurerm_resource_group.partner.location
  version                       = "12.0"
  minimum_tls_version           = "1.2"
  public_network_access_enabled = true

  # The same administrator, stated again. Authentication is a property of the
  # SERVER, not of the failover group, and the geo-secondary becomes the
  # primary -- a server configured differently would authenticate differently
  # after a failover, which is the kind of gap a drill finds and an outage
  # does not.
  azuread_administrator {
    login_username              = var.entra_admin_login
    object_id                   = var.entra_admin_object_id
    tenant_id                   = var.tenant_id
    azuread_authentication_only = true
  }

  tags = local.tags
}

# ── the firewall, one address wide ─────────────────────────────────────────
# Public access with a single allowed client, not a private endpoint. Week 14
# already proved the private-endpoint path on a database; a failover group
# behind private endpoints needs private DNS resolving a listener CNAME in
# whichever region is currently primary, which is a week of its own rather
# than a line in this one. The post says that plainly.
#
# Azure's own "Allow Azure services" rule (0.0.0.0) is deliberately NOT
# created: it admits every Azure tenant's resources, not just this
# subscription's.
resource "azurerm_mssql_firewall_rule" "client_primary" {
  count            = var.client_ip == "" ? 0 : 1
  name             = "client"
  server_id        = azurerm_mssql_server.primary.id
  start_ip_address = var.client_ip
  end_ip_address   = var.client_ip
}

resource "azurerm_mssql_firewall_rule" "client_partner" {
  count            = var.client_ip == "" ? 0 : 1
  name             = "client"
  server_id        = azurerm_mssql_server.partner.id
  start_ip_address = var.client_ip
  end_ip_address   = var.client_ip
}

# ── the database ───────────────────────────────────────────────────────────
# Only the primary's database is declared. The failover group creates the
# geo-secondary itself, with the same service tier and compute size, which is
# also why the cost doubles rather than being a choice made twice.
resource "azurerm_mssql_database" "orders" {
  name      = "orders"
  server_id = azurerm_mssql_server.primary.id
  sku_name  = var.sku_name
  collation = "SQL_Latin1_General_CP1_CI_AS"

  # Hyperscale calls this read_replica_count in the provider and
  # "high-availability secondary replicas" in the portal. Azure's default is
  # 1; this is 0 deliberately, because a Hyperscale geo-secondary INHERITS the
  # primary's high-availability setting -- the default would have bought four
  # compute replicas for a week that needs two.
  read_replica_count = var.ha_replicas

  # Hyperscale has no max size to set: storage grows between 10 GB and 128 TB
  # and bills on actual allocation. max_size_gb is therefore not declared.
  #
  # Local backup redundancy, not the RA-GRS default. RA-GRS is 0.24/GB/month
  # against 0.096 and buys geo-restore, which is a different mechanism from
  # the one this week measures.
  storage_account_type = "Local"
  zone_redundant       = false

  tags = local.tags
}

# ── the failover group ─────────────────────────────────────────────────────
# The name is globally unique within database.windows.net, so a collision
# fails at apply rather than at plan.
#
# Manual is Azure's "Customer managed" policy and is what Microsoft
# recommends. The alternative, Automatic, fires for EVERY group in a region at
# once, cannot be triggered for one group, and waits a grace period of at
# least an hour -- so it is unusable as a drill and unusable as a targeted
# recovery.
resource "azurerm_mssql_failover_group" "orders" {
  name      = "fog-orders-${local.suffix}"
  server_id = azurerm_mssql_server.primary.id
  databases = [azurerm_mssql_database.orders.id]

  partner_server {
    id = azurerm_mssql_server.partner.id
  }

  read_write_endpoint_failover_policy {
    mode = "Manual"
  }

  # Left off on purpose, and it is Azure's default. With the read-only
  # listener's failover disabled, read-only sessions cannot connect while the
  # secondary is unavailable -- which keeps the primary's performance out of
  # the hands of a failing secondary. Enabling it is the opposite trade.
  readonly_endpoint_failover_policy_enabled = false

  tags = local.tags

  # Seeding the geo-secondary happens before replication starts, and the apply
  # does not return until it has. An empty database is quick; the documented
  # rate is up to 500 GB/hour.
  timeouts {
    create = "60m"
  }
}
