terraform {
  required_version = "~> 1.17"

  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
      # Minor-pinned: patch/minor updates arrive via Dependabot PRs (which get a plan),
      # never silently on the next init. The exact version is locked in .terraform.lock.hcl.
      version = "~> 5.15"
    }
  }

  # Remote state in the storage account created by infra/bootstrap/bootstrap.sh.
  # Account/RG names come from backend.hcl (terraform init -backend-config=backend.hcl).
  backend "azurerm" {
    container_name = "tfstate"
    key            = "dev.tfstate"
    # Entra ID auth instead of storage account keys: the account has shared-key
    # access disabled, so there is no key that could leak.
    use_azuread_auth = true
    use_oidc         = true # CI: GitHub OIDC token; locally falls back to az login
  }
}

provider "azurerm" {
  features {
    key_vault {
      # Purge protection forbids purging, so don't try: destroy leaves the vault
      # soft-deleted for 7 days (see docs/runbook-teardown.md).
      purge_soft_delete_on_destroy = false
    }
  }

  # The CI identity only has rights on one resource group, so it can't register
  # resource providers at subscription level. bootstrap.sh registers them once instead.
  resource_provider_registrations = "none"
  storage_use_azuread             = true
  use_oidc                        = true
}
