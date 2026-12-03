variable "name" {
  type = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "daily_quota_gb" {
  description = "Hard daily ingestion cap. Stops a log storm (or a logging bug in a loop) from running up the bill."
  type        = number
  default     = 0.1
}

variable "tags" {
  type = map(string)
}

resource "azurerm_log_analytics_workspace" "this" {
  name                = var.name
  location            = var.location
  resource_group_name = var.resource_group_name
  sku                 = "PerGB2018"
  retention_in_days   = 30 # 30 days is included in the price; longer retention bills per GB
  daily_quota_gb      = var.daily_quota_gb
  tags                = var.tags
}

output "id" {
  value = azurerm_log_analytics_workspace.this.id
}
