variable "name" {
  type = string
}

variable "location" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "address_space" {
  # Any private (RFC 1918) range works; this VNet isn't peered or VPN-connected.
  # Change it only if it ever has to connect to a network that uses the same range.
  type    = string
  default = "10.0.0.0/24"
}

variable "tags" {
  type = map(string)
}

output "vnet_id" {
  value = azurerm_virtual_network.this.id
}

output "apps_subnet_id" {
  value = azurerm_subnet.apps.id
}

output "private_endpoints_subnet_id" {
  value = azurerm_subnet.private_endpoints.id
}
