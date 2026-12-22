terraform {
  required_version = ">= 1.10.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.2"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  cloud {
    organization = "Katta"

    workspaces {
      name    = "azure-week-18-dev"
      project = "Azure Platform Lab"
    }
  }
}

provider "azurerm" {
  features {}
  subscription_id = var.subscription_id
  tenant_id       = var.tenant_id

  # The account has shared access keys turned off, so the provider has no key
  # to upload a blob with. This switches the data plane to the signed-in Entra
  # identity -- which then needs Storage Blob Data Contributor, a DATA-plane
  # role that subscription Owner does not include.
  storage_use_azuread = true
}
