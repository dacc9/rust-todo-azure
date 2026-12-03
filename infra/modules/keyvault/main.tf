variable "name" {
  type = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "log_analytics_workspace_id" {
  type = string
}

variable "secrets_officer_object_id" {
  description = "Entra object ID of the human who sets secret values (az keyvault secret set). Nobody else can write secrets."
  type        = string
}

variable "enable_private_endpoint" {
  type = bool
}

variable "vnet_id" {
  type = string
}

variable "private_endpoints_subnet_id" {
  type = string
}

variable "tags" {
  type = map(string)
}

data "azurerm_client_config" "current" {}

# No prevent_destroy: soft delete + purge protection already make a deleted vault
# recoverable for 7 days, and prevent_destroy would block the teardown runbook.
# tflint-ignore: azurerm_resources_missing_prevent_destroy
resource "azurerm_key_vault" "this" {
  #checkov:skip=CKV_AZURE_109:Firewall default-allow is deliberate while enable_private_endpoint=false (private networking costs more than the budget). Access still needs Entra auth + RBAC.
  #checkov:skip=CKV_AZURE_189:Same as CKV_AZURE_109; public access is turned off automatically when enable_private_endpoint=true.
  #checkov:skip=CKV2_AZURE_32:Private endpoint exists but is optional (enable_private_endpoint) because it bills hourly.
  name                = var.name
  location            = var.location
  resource_group_name = var.resource_group_name
  tenant_id           = data.azurerm_client_config.current.tenant_id
  sku_name            = "standard" # Premium (HSM-backed keys) isn't needed: we only store two secrets

  # RBAC instead of access policies: permissions live in Azure RBAC, so they're
  # visible in the same place as every other role assignment and can be scoped per vault.
  rbac_authorization_enabled = true

  # Soft delete + purge protection: a deleted secret (or vault) can be recovered for
  # 7 days, and nobody, including an attacker holding Owner, can purge it early.
  soft_delete_retention_days = 7
  purge_protection_enabled   = true

  public_network_access_enabled = !var.enable_private_endpoint
  network_acls {
    default_action = var.enable_private_endpoint ? "Deny" : "Allow"
    bypass         = "AzureServices"
  }

  tags = var.tags
}

resource "azurerm_role_assignment" "secrets_officer" {
  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = var.secrets_officer_object_id
}

# Every secret read/write and every denied request ends up in Log Analytics, so
# "who read database-url at 03:00?" has an answer.
resource "azurerm_monitor_diagnostic_setting" "kv" {
  name                       = "to-log-analytics"
  target_resource_id         = azurerm_key_vault.this.id
  log_analytics_workspace_id = var.log_analytics_workspace_id

  enabled_log {
    category_group = "audit"
  }
}

# --- Optional private endpoint (enable_private_endpoint = true) -------------

resource "azurerm_private_dns_zone" "kv" {
  count               = var.enable_private_endpoint ? 1 : 0
  name                = "privatelink.vaultcore.azure.net"
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "kv" {
  count               = var.enable_private_endpoint ? 1 : 0
  name                = "kv-dns-link"
  private_dns_zone_id = azurerm_private_dns_zone.kv[0].id
  virtual_network_id  = var.vnet_id
  tags                = var.tags
}

resource "azurerm_private_endpoint" "kv" {
  count               = var.enable_private_endpoint ? 1 : 0
  name                = "pe-${var.name}"
  location            = var.location
  resource_group_name = var.resource_group_name
  subnet_id           = var.private_endpoints_subnet_id
  tags                = var.tags

  private_service_connection {
    name                           = "kv"
    private_connection_resource_id = azurerm_key_vault.this.id
    subresource_names              = ["vault"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "kv"
    private_dns_zone_ids = [azurerm_private_dns_zone.kv[0].id]
  }
}

output "id" {
  value = azurerm_key_vault.this.id
}

output "name" {
  value = azurerm_key_vault.this.name
}

output "vault_uri" {
  value = azurerm_key_vault.this.vault_uri
}
