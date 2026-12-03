# VNet + subnets. A VNet on its own is free; it only starts costing money once
# something billable is attached (Container Apps env integration, private endpoint),
# which is gated by `enable_private_endpoint` in envs/dev.

resource "azurerm_virtual_network" "this" {
  name                = var.name
  location            = var.location
  resource_group_name = var.resource_group_name
  address_space       = [var.address_space]
  tags                = var.tags
}

# Container Apps (workload-profiles env) needs a dedicated subnet delegated to
# Microsoft.App/environments; /27 is the smallest size Azure accepts for it.
resource "azurerm_subnet" "apps" {
  name                 = "snet-apps"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [cidrsubnet(var.address_space, 3, 0)] # 10.0.0.0/27

  delegation {
    name = "containerapps"
    service_delegation {
      name    = "Microsoft.App/environments"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

resource "azurerm_subnet" "private_endpoints" {
  name                 = "snet-private-endpoints"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.this.name
  # /29 is Azure's smallest subnet (8 addresses, 5 reserved by Azure); one Key Vault
  # private endpoint uses 1 IP.
  address_prefixes = [cidrsubnet(var.address_space, 5, 4)] # 10.0.0.32/29
  # Enforce NSG rules on private endpoint traffic too (off by default in Azure).
  private_endpoint_network_policies = "Enabled"
}

# NSGs are free. Default rules already deny inbound from Internet; the apps subnet
# only opens 443 for the external Container Apps ingress. Port 80 stays closed: the
# app never serves HTTP, and a closed port can't be used for an SSL-stripping
# downgrade of the first request. Only applies when enable_private_endpoint = true.
resource "azurerm_network_security_group" "apps" {
  name                = "nsg-${var.name}-apps"
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags

  security_rule {
    name                       = "allow-https-inbound"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "443"
    source_address_prefix      = "Internet"
    destination_address_prefix = "VirtualNetwork"
  }
}

resource "azurerm_network_security_group" "private_endpoints" {
  name                = "nsg-${var.name}-pe"
  location            = var.location
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_subnet_network_security_group_association" "apps" {
  subnet_id                 = azurerm_subnet.apps.id
  network_security_group_id = azurerm_network_security_group.apps.id
}

resource "azurerm_subnet_network_security_group_association" "private_endpoints" {
  subnet_id                 = azurerm_subnet.private_endpoints.id
  network_security_group_id = azurerm_network_security_group.private_endpoints.id
}
