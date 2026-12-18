# Private DNS zones for one isolation domain (Team or PU).
# Spec section 3.2: Team zones live in sub-bb-connectivity, PU zones in
# sub-bb-prod-pu-isolated. The same zone names exist twice, never linked
# to the same VNet, so neither side can resolve the other's endpoints.

terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
    }
  }
}

variable "resource_group_name" {
  type = string
}

variable "zone_names" {
  type = list(string)
}

variable "vnet_links" {
  description = "Map of link name => VNet ID. Every zone is linked to every VNet in this map."
  type        = map(string)
}

variable "tags" {
  type    = map(string)
  default = {}
}

locals {
  links = {
    for pair in setproduct(var.zone_names, keys(var.vnet_links)) :
    "${pair[0]}|${pair[1]}" => {
      zone    = pair[0]
      vnet_id = var.vnet_links[pair[1]]
      name    = pair[1]
    }
  }
}

resource "azurerm_private_dns_zone" "this" {
  for_each            = toset(var.zone_names)
  name                = each.value
  resource_group_name = var.resource_group_name
  tags                = var.tags
}

resource "azurerm_private_dns_zone_virtual_network_link" "this" {
  for_each              = local.links
  name                  = each.value.name
  resource_group_name   = var.resource_group_name
  private_dns_zone_name = azurerm_private_dns_zone.this[each.value.zone].name
  virtual_network_id    = each.value.vnet_id
  registration_enabled  = false
  tags                  = var.tags
}

output "zone_ids" {
  description = "Map of zone name => zone ID."
  value       = { for k, z in azurerm_private_dns_zone.this : k => z.id }
}
