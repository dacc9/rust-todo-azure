terraform {
  required_version = "~> 1.17"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.15"
    }
    azuread = {
      source  = "hashicorp/azuread"
      version = "~> 3.10"
    }
  }

  # Same hardened state account as envs/dev, separate key.
  # terraform init -backend-config=../../envs/dev/backend.hcl
  backend "azurerm" {
    container_name   = "tfstate"
    key              = "identity.tfstate"
    use_azuread_auth = true
  }
}

# Run locally by a human (Owner + permission to create app registrations), never by CI:
# an identity that can create identities or grant itself roles defeats the point.
provider "azurerm" {
  features {}
  resource_provider_registrations = "none"
  storage_use_azuread             = true
}

provider "azuread" {}
