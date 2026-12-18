# Spoke 3 PU engineering desktops (spec 7.3): pooled AVD host pool with the
# anti-exfiltration RDP properties, Private Link for connections and feed.
#
# Not yet here: session hosts (golden image, Entra join, ephemeral OS disk),
# scaling plan, the "global" feed Private Endpoint. Screen capture
# protection and watermarking are session-host settings (GPO/Intune), not
# RDP properties.

terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
    }
  }
}

variable "name" {
  type    = string
  default = "pu"
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "private_endpoint_subnet_id" {
  type = string
}

variable "private_dns_zone_ids" {
  type = map(string)
}

variable "max_sessions_per_host" {
  type    = number
  default = 4
}

variable "tags" {
  type    = map(string)
  default = {}
}

locals {
  wvd_zone = contains(keys(var.private_dns_zone_ids), "privatelink.wvd.microsoft.com") ? [var.private_dns_zone_ids["privatelink.wvd.microsoft.com"]] : []

  # Spec 7.3 anti-exfiltration controls that live in RDP properties.
  rdp_properties = join(";", [
    "redirectclipboard:i:0",
    "drivestoredirect:s:",
    "usbdevicestoredirect:s:",
    "redirectprinters:i:0",
    "redirectcomports:i:0",
    "redirectsmartcards:i:0",
  ])
}

resource "azurerm_virtual_desktop_host_pool" "this" {
  name                     = "vdpool-bb-${var.name}"
  resource_group_name      = var.resource_group_name
  location                 = var.location
  type                     = "Pooled"
  load_balancer_type       = "BreadthFirst"
  maximum_sessions_allowed = var.max_sessions_per_host
  start_vm_on_connect      = true
  custom_rdp_properties    = local.rdp_properties
  public_network_access    = "Disabled"
  tags                     = var.tags
}

resource "azurerm_virtual_desktop_application_group" "desktop" {
  name                = "vdag-bb-${var.name}-desktop"
  resource_group_name = var.resource_group_name
  location            = var.location
  type                = "Desktop"
  host_pool_id        = azurerm_virtual_desktop_host_pool.this.id
  tags                = var.tags
}

resource "azurerm_virtual_desktop_workspace" "this" {
  name                          = "vdws-bb-${var.name}"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  public_network_access_enabled = false
  tags                          = var.tags
}

resource "azurerm_virtual_desktop_workspace_application_group_association" "this" {
  workspace_id         = azurerm_virtual_desktop_workspace.this.id
  application_group_id = azurerm_virtual_desktop_application_group.desktop.id
}

module "pe_hostpool" {
  source               = "../private-endpoint"
  name                 = "pe-${azurerm_virtual_desktop_host_pool.this.name}"
  resource_group_name  = var.resource_group_name
  location             = var.location
  subnet_id            = var.private_endpoint_subnet_id
  target_resource_id   = azurerm_virtual_desktop_host_pool.this.id
  subresource_names    = ["connection"]
  private_dns_zone_ids = local.wvd_zone
  tags                 = var.tags
}

module "pe_feed" {
  source               = "../private-endpoint"
  name                 = "pe-${azurerm_virtual_desktop_workspace.this.name}"
  resource_group_name  = var.resource_group_name
  location             = var.location
  subnet_id            = var.private_endpoint_subnet_id
  target_resource_id   = azurerm_virtual_desktop_workspace.this.id
  subresource_names    = ["feed"]
  private_dns_zone_ids = local.wvd_zone
  tags                 = var.tags
}

output "host_pool_id" {
  value = azurerm_virtual_desktop_host_pool.this.id
}

output "application_group_id" {
  value = azurerm_virtual_desktop_application_group.desktop.id
}
