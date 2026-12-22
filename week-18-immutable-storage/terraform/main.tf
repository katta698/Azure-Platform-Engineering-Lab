locals {
  suffix = "wk18-dev-scus-001"

  tags = {
    week       = "18"
    env        = "dev"
    managed-by = "terraform"
  }
}

resource "azurerm_resource_group" "lab" {
  name     = "rg-immutable-${local.suffix}"
  location = var.location
  tags     = local.tags
}

# Versioning is the part people skip. An immutability policy protects blob
# VERSIONS; with versioning off, an overwrite has no previous version to
# protect and the guarantee is weaker than it reads.
resource "azurerm_storage_account" "sa" {
  name                     = "stwk18devscus001"
  resource_group_name      = azurerm_resource_group.lab.name
  location                 = azurerm_resource_group.lab.location
  account_tier             = "Standard"
  account_replication_type = "LRS"
  account_kind             = "StorageV2"

  https_traffic_only_enabled      = true
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false
  shared_access_key_enabled       = false

  blob_properties {
    versioning_enabled = true
  }

  tags = local.tags
}

# Three containers, because the week needs a control.
#
#   locked    gets a time-based policy that is LOCKED by hand in the portal
#   unlocked  gets the same policy and is never locked -- the control
#   hold      gets a legal hold, which Terraform cannot set at all
locals {
  containers = ["locked", "unlocked", "hold"]
}

resource "azurerm_storage_container" "c" {
  for_each = toset(local.containers)

  name                  = each.key
  storage_account_id    = azurerm_storage_account.sa.id
  container_access_type = "private"
}

# Storage Blob Data Contributor on the ACCOUNT, for the identity running
# Terraform. Narrowest role that can upload a blob; Owner cannot.
resource "azurerm_role_assignment" "deployer_blob" {
  count = var.deployer_object_id == "" ? 0 : 1

  scope                = azurerm_storage_account.sa.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = var.deployer_object_id
}

# One identical blob per container. Identical on purpose: the control in
# figure 08 is only a control if the thing being deleted is the same.
resource "azurerm_storage_blob" "evidence" {
  for_each = azurerm_storage_container.c

  name                 = "evidence.txt"
  storage_container_id = each.value.id
  type                 = "Block"
  source_content       = "week 18 evidence blob, ${var.blob_bytes} bytes requested"
  content_type         = "text/plain"

  # Without the data-plane role this is where the apply stops, after the
  # account and the containers have been created successfully.
  depends_on = [azurerm_role_assignment.deployer_blob]
}

# Created UNLOCKED, deliberately.
#
# Locking is the irreversible step and it is the thing the week teaches, so a
# reader performs it in the portal and photographs the warning. Terraform
# doing it silently would hide the only decision that cannot be undone --
# and would make `terraform destroy` impossible on the first run without
# anyone having chosen that.
resource "azurerm_storage_container_immutability_policy" "locked" {
  storage_container_resource_manager_id = azurerm_storage_container.c["locked"].id
  immutability_period_in_days           = var.retention_days
  locked                                = false

  # The blob has to exist before the policy, or there is nothing to protect
  # when the figure is taken.
  depends_on = [azurerm_storage_blob.evidence]
}

resource "azurerm_storage_container_immutability_policy" "unlocked" {
  storage_container_resource_manager_id = azurerm_storage_container.c["unlocked"].id
  immutability_period_in_days           = var.retention_days
  locked                                = false

  depends_on = [azurerm_storage_blob.evidence]
}

# The cost half of the week, and it argues with the immutability half.
#
# A lifecycle rule cannot delete a blob an immutability policy protects. The
# rule still runs and the delete action is still refused, and nothing reports
# it -- so the data keeps billing in a tier you believe it has left.
resource "azurerm_storage_management_policy" "lifecycle" {
  storage_account_id = azurerm_storage_account.sa.id

  rule {
    name    = "age-out"
    enabled = true

    filters {
      blob_types = ["blockBlob"]
    }

    actions {
      base_blob {
        tier_to_cool_after_days_since_modification_greater_than    = 30
        tier_to_archive_after_days_since_modification_greater_than = 90
        delete_after_days_since_modification_greater_than          = 365
      }
    }
  }
}
