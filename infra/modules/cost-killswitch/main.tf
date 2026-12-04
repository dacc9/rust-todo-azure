# Cost kill switch: budget at 100% actual spend -> action group -> Automation runbook
# that disables the frontend's ingress. Pay-As-You-Go subscriptions can't have a
# spending limit, and budgets on their own only send email.

variable "name_suffix" {
  type = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "app_id" {
  description = "Resource ID of the container app to take offline (the only public entry point)."
  type        = string
}

variable "identity_name" {
  description = "User-assigned identity created by infra/bootstrap/identity, because CI can't grant roles."
  type        = string
  default     = "id-rusttodo-killswitch"
}

variable "webhook_expiry" {
  description = "The webhook URL is a bearer credential, so it expires. One year is the portal's default; renew it (or the switch stops working) by changing this date."
  type        = string
  default     = "2027-12-01T00:00:00Z"
}

variable "tags" {
  type = map(string)
}

data "azurerm_user_assigned_identity" "killswitch" {
  name                = var.identity_name
  resource_group_name = var.resource_group_name
}

resource "azurerm_automation_account" "this" {
  #checkov:skip=CKV2_AZURE_24:Azure Monitor calls the webhook over the public endpoint; a private endpoint would bill hourly. The webhook can only start the runbook below.
  name                = "aa-${var.name_suffix}"
  location            = var.location
  resource_group_name = var.resource_group_name
  sku_name            = "Basic" # the first 500 job minutes a month are free; one run takes about a minute
  # Webhooks don't work with local authentication disabled. The only webhook starts
  # one runbook, and that runbook can only switch the app off.
  local_authentication_enabled  = true
  public_network_access_enabled = true

  identity {
    type         = "UserAssigned"
    identity_ids = [data.azurerm_user_assigned_identity.killswitch.id]
  }

  tags = var.tags
}

resource "azurerm_automation_runbook" "disable_ingress" {
  name                    = "Disable-AppIngress"
  location                = var.location
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  runbook_type            = "PowerShell72"
  description             = "Cost kill switch: disables the frontend's ingress."
  log_verbose             = false
  log_progress            = false

  content = templatefile("${path.module}/Disable-AppIngress.ps1.tftpl", {
    app_id    = var.app_id
    client_id = data.azurerm_user_assigned_identity.killswitch.client_id
  })

  tags = var.tags

  lifecycle {
    # Created as PowerShell72, but newer Automation API versions report it as
    # "PowerShell" (the 7.2 runtime moved to a separate field), so without this
    # every plan deletes and recreates the runbook.
    ignore_changes = [runbook_type]
  }
}

resource "azurerm_automation_webhook" "budget" {
  name                    = "budget-exceeded"
  resource_group_name     = var.resource_group_name
  automation_account_name = azurerm_automation_account.this.name
  runbook_name            = azurerm_automation_runbook.disable_ingress.name
  expiry_time             = var.webhook_expiry
  enabled                 = true
}

resource "azurerm_monitor_action_group" "killswitch" {
  name                = "ag-${var.name_suffix}-killswitch"
  resource_group_name = var.resource_group_name
  short_name          = "killswitch" # max 12 characters; shown in notifications

  automation_runbook_receiver {
    name                    = "disable-ingress"
    automation_account_id   = azurerm_automation_account.this.id
    runbook_name            = azurerm_automation_runbook.disable_ingress.name
    webhook_resource_id     = azurerm_automation_webhook.budget.id
    is_global_runbook       = false
    service_uri             = azurerm_automation_webhook.budget.uri
    use_common_alert_schema = true
  }

  tags = var.tags
}

output "action_group_id" {
  value = azurerm_monitor_action_group.killswitch.id
}
