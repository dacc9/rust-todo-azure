terraform {
  required_version = "~> 1.17"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = ">= 5.15" # modules set a floor; the root module pins the exact range
    }
  }
}
