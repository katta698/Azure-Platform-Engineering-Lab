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

  # TEMPORARILY COMMENTED OUT, 2026-12-12. HashiCorp's status page reports a
  # Major System Outage and app.terraform.io/.well-known/terraform.json times
  # out, so `terraform init` cannot reach the backend at all.
  #
  # This week therefore runs on LOCAL state, which is normally forbidden here.
  # The migration back is one command once HCP answers:
  #
  #     uncomment this block, then: terraform init -migrate-state
  #
  # Terraform will offer to copy the local state into the workspace. The local
  # file is gitignored and backed up by deploy.sh before every apply, because
  # losing it would orphan resources that bill.
  #
  # cloud {
  #   organization = "Katta"
  #
  #   workspaces {
  #     name    = "azure-week-17-dev"
  #     project = "Azure Platform Lab"
  #   }
  # }
}

provider "azurerm" {
  features {}
  subscription_id = var.subscription_id
  tenant_id       = var.tenant_id
}
