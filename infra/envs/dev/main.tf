data "azurerm_resource_group" "this" {
  name = var.resource_group_name
}

locals {
  location = data.azurerm_resource_group.this.location
  # Globally unique names (Key Vault) need a suffix; derive it from the RG ID so it's
  # stable without a random provider or extra state.
  suffix = "rusttodo-dev"
  unique = substr(sha1(data.azurerm_resource_group.this.id), 0, 6)

  # azurerm has no provider-level default tags, so every resource takes this map.
  # The `project` tag is also enforced by policy below.
  tags = {
    project     = "portfolio"
    environment = "dev"
    managed_by  = "terraform"
  }
}

module "network" {
  source              = "../../modules/network"
  name                = "vnet-${local.suffix}"
  location            = local.location
  resource_group_name = var.resource_group_name
  tags                = local.tags
}

module "observability" {
  source              = "../../modules/observability"
  name                = "log-${local.suffix}"
  location            = local.location
  resource_group_name = var.resource_group_name
  tags                = local.tags
}

module "keyvault" {
  source                      = "../../modules/keyvault"
  name                        = "kv-rusttodo-${local.unique}"
  location                    = local.location
  resource_group_name         = var.resource_group_name
  log_analytics_workspace_id  = module.observability.id
  secrets_officer_object_id   = var.secrets_officer_object_id
  enable_private_endpoint     = var.enable_private_endpoint
  vnet_id                     = module.network.vnet_id
  private_endpoints_subnet_id = module.network.private_endpoints_subnet_id
  tags                        = local.tags
}

module "app" {
  source                     = "../../modules/app"
  name_suffix                = local.suffix
  location                   = local.location
  resource_group_name        = var.resource_group_name
  log_analytics_workspace_id = module.observability.id
  key_vault_id               = module.keyvault.id
  key_vault_uri              = module.keyvault.vault_uri
  infrastructure_subnet_id   = var.enable_private_endpoint ? module.network.apps_subnet_id : null
  backend_image              = var.backend_image
  frontend_image             = var.frontend_image
  tags                       = local.tags
}

module "cost_killswitch" {
  source              = "../../modules/cost-killswitch"
  name_suffix         = local.suffix
  location            = local.location
  resource_group_name = var.resource_group_name
  app_id              = module.app.frontend_id
  tags                = local.tags
}

# --- Guardrails: Azure Policy (built-in definitions, assigned to this RG) ---
# Terraform + checkov catch mistakes in code; policy catches anything that reaches
# Azure another way (portal click, az CLI, a different pipeline).

resource "azurerm_resource_group_policy_assignment" "allowed_locations" {
  name                 = "allowed-locations"
  display_name         = "Allowed locations"
  resource_group_id    = data.azurerm_resource_group.this.id
  policy_definition_id = "/providers/Microsoft.Authorization/policyDefinitions/e56962a6-4747-49cd-b67b-bf8b01975c4c"
  parameters = jsonencode({
    listOfAllowedLocations = { value = [local.location] }
  })
}

resource "azurerm_resource_group_policy_assignment" "require_project_tag" {
  name                 = "require-project-tag"
  display_name         = "Require a 'project' tag on resources"
  resource_group_id    = data.azurerm_resource_group.this.id
  policy_definition_id = "/providers/Microsoft.Authorization/policyDefinitions/871b6d14-10aa-478d-b590-94f262ecfa99"
  parameters = jsonencode({
    tagName = { value = "project" }
  })
}

resource "azurerm_resource_group_policy_assignment" "deny_public_storage" {
  name                 = "deny-public-storage"
  display_name         = "Storage accounts must not allow public blob access"
  resource_group_id    = data.azurerm_resource_group.this.id
  policy_definition_id = "/providers/Microsoft.Authorization/policyDefinitions/4fa4b6c0-31ca-4c0d-b10d-24b96f62a751"
  parameters = jsonencode({
    effect = { value = "deny" } # the built-in defaults to audit; deny actually blocks it
  })
}

# --- Cost guardrail ---------------------------------------------------------

resource "azurerm_consumption_budget_resource_group" "this" {
  name              = "budget-portfolio"
  resource_group_id = data.azurerm_resource_group.this.id
  amount            = 5
  time_grain        = "Monthly"

  time_period {
    start_date = var.budget_start_date
  }

  notification {
    enabled        = true
    threshold      = 50
    operator       = "GreaterThan"
    threshold_type = "Actual"
    contact_emails = [var.budget_alert_email]
  }

  notification {
    enabled        = true
    threshold      = 100
    operator       = "GreaterThan"
    threshold_type = "Forecasted" # warns before the money is spent, not after
    contact_emails = [var.budget_alert_email]
  }

  # Actually spent the whole budget: take the app off the internet (cost kill switch).
  notification {
    enabled        = true
    threshold      = 100
    operator       = "GreaterThanOrEqualTo"
    threshold_type = "Actual"
    contact_emails = [var.budget_alert_email]
    contact_groups = [module.cost_killswitch.action_group_id]
  }

  lifecycle {
    ignore_changes = [time_period] # Azure rejects moving the start date later
  }
}
