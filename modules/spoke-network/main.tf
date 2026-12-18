# Generic spoke VNet: subnets, one forced-tunnel route table and one NSG.
# Spec section 6.4: every spoke subnet gets a route table with BGP route
# propagation disabled, and Private Endpoint subnets get
# privateEndpointNetworkPolicies = RouteTableEnabled.

terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
    }
  }
}

variable "name" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "address_space" {
  type = list(string)
}

variable "dns_servers" {
  description = "Custom DNS (the DNS Private Resolver inbound IP of this isolation domain)."
  type        = list(string)
  default     = []
}

variable "subnets" {
  description = "Subnet name => settings."
  type = map(object({
    cidr               = string
    private_endpoints  = optional(bool, false)
    attach_route_table = optional(bool, true)
    attach_nsg         = optional(bool, true)
    delegation         = optional(string)
    extra_routes       = optional(map(string), {}) # cidr => next hop IP, subnet-specific
  }))
}

variable "routes" {
  description = "Route table entries: destination CIDR => next hop (NVA ILB) IP."
  type        = map(string)
}

variable "tags" {
  type    = map(string)
  default = {}
}

resource "azurerm_virtual_network" "this" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  address_space       = var.address_space
  dns_servers         = var.dns_servers
  tags                = var.tags
}

resource "azurerm_subnet" "this" {
  for_each                          = var.subnets
  name                              = each.key
  resource_group_name               = var.resource_group_name
  virtual_network_name              = azurerm_virtual_network.this.name
  address_prefixes                  = [each.value.cidr]
  private_endpoint_network_policies = each.value.private_endpoints ? "RouteTableEnabled" : "Disabled"
  default_outbound_access_enabled   = false

  dynamic "delegation" {
    for_each = each.value.delegation == null ? [] : [each.value.delegation]
    content {
      name = "delegation"
      service_delegation {
        name = delegation.value
      }
    }
  }
}

# One route table per subnet, so a subnet can carry extra routes
# (e.g. AVD -> PE subnet through the NVA) without affecting the others.
resource "azurerm_route_table" "this" {
  for_each                      = { for k, s in var.subnets : k => s if s.attach_route_table }
  name                          = "rt-${each.key}"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  bgp_route_propagation_enabled = false
  tags                          = var.tags

  dynamic "route" {
    for_each = merge(var.routes, each.value.extra_routes)
    content {
      name                   = replace(replace(route.key, ".", "-"), "/", "_")
      address_prefix         = route.key
      next_hop_type          = "VirtualAppliance"
      next_hop_in_ip_address = route.value
    }
  }
}

resource "azurerm_subnet_route_table_association" "this" {
  for_each       = azurerm_route_table.this
  subnet_id      = azurerm_subnet.this[each.key].id
  route_table_id = each.value.id
}

resource "azurerm_network_security_group" "this" {
  name                = "nsg-${var.name}"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_subnet_network_security_group_association" "this" {
  for_each                  = { for k, s in var.subnets : k => s if s.attach_nsg }
  subnet_id                 = azurerm_subnet.this[each.key].id
  network_security_group_id = azurerm_network_security_group.this.id
}

output "vnet_id" {
  value = azurerm_virtual_network.this.id
}

output "vnet_name" {
  value = azurerm_virtual_network.this.name
}

output "subnet_ids" {
  value = { for k, s in azurerm_subnet.this : k => s.id }
}

output "nsg_id" {
  value = azurerm_network_security_group.this.id
}
