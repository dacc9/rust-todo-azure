config {
  call_module_type = "local" # lint the modules through the root that uses them
}

plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

# Azure-specific checks: invalid SKUs, VM sizes, region names etc. that
# `terraform validate` can't know about.
plugin "azurerm" {
  enabled = true
  version = "0.33.0"
  source  = "github.com/terraform-linters/tflint-ruleset-azurerm"
}
