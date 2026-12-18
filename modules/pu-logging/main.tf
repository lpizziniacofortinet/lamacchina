# PU-side logging with zero L3 bridge to the Team hub (spec v1.6, 6.3):
#
#   Pair B --syslog TCP 6514/TLS--> Linux collector (AMA) 10.100.53.4
#     --> AMPLS Private Endpoint (snet-pu-hub-pe)
#     --> Data Collection Endpoint + Rule --> law-bb-pu-weu
#   Sentinel (sub-bb-management) queries law-bb-pu-weu cross-workspace.
#
# The workspace only accepts ingestion through Private Link; queries stay
# open so Sentinel and the portal can read it over the Azure backbone.

terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
    }
    tls = {
      source = "hashicorp/tls"
    }
  }
}

variable "unique" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "collector_subnet_id" {
  type = string
}

variable "collector_ip" {
  type    = string
  default = "10.100.53.4"
}

variable "collector_vm_size" {
  type    = string
  default = "Standard_B2s"
}

variable "private_endpoint_subnet_id" {
  description = "snet-pu-hub-pe, where the AMPLS Private Endpoint lives."
  type        = string
}

variable "private_dns_zone_ids" {
  description = "PU zone name => ID (must include the Azure Monitor zones)."
  type        = map(string)
}

variable "egress_next_hop" {
  description = "Pair B ILB: the collector reaches apt mirrors and Entra ID through Pair B."
  type        = string
}

variable "syslog_source_cidrs" {
  description = "Pair B subnets allowed to send syslog (trust and, if present, mgmt)."
  type        = list(string)
}

variable "bastion_cidr" {
  description = "PU Bastion subnet, allowed to SSH to the collector. null = no SSH rule."
  type        = string
  default     = null
}

variable "retention_in_days" {
  type    = number
  default = 90
}

variable "reader_principal_ids" {
  description = "Principals (e.g. the Team SOC group) that get Log Analytics Reader on law-bb-pu-weu for Sentinel cross-workspace queries."
  type        = list(string)
  default     = []
}

variable "tags" {
  type    = map(string)
  default = {}
}

locals {
  monitor_zones = [
    "privatelink.monitor.azure.com",
    "privatelink.oms.opinsights.azure.com",
    "privatelink.ods.opinsights.azure.com",
    "privatelink.agentsvc.azure-automation.net",
    "privatelink.blob.core.windows.net",
  ]

  ampls_zone_ids = [
    for z in local.monitor_zones : var.private_dns_zone_ids[z]
    if contains(keys(var.private_dns_zone_ids), z)
  ]
}

# ---------------------------------------------------------------- Workspace + AMPLS

resource "azurerm_log_analytics_workspace" "pu" {
  name                       = "law-bb-pu-weu-${var.unique}"
  resource_group_name        = var.resource_group_name
  location                   = var.location
  sku                        = "PerGB2018"
  retention_in_days          = var.retention_in_days
  internet_ingestion_enabled = false
  internet_query_enabled     = true
  tags                       = var.tags
}

resource "azurerm_monitor_private_link_scope" "pu" {
  name                  = "ampls-bb-pu-weu"
  resource_group_name   = var.resource_group_name
  ingestion_access_mode = "PrivateOnly"
  query_access_mode     = "Open"
  tags                  = var.tags
}

resource "azurerm_monitor_data_collection_endpoint" "pu" {
  name                          = "dce-bb-pu-weu"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  kind                          = "Linux"
  public_network_access_enabled = false
  tags                          = var.tags
}

resource "azurerm_monitor_private_link_scoped_service" "workspace" {
  name                = "law-bb-pu-weu"
  resource_group_name = var.resource_group_name
  scope_name          = azurerm_monitor_private_link_scope.pu.name
  linked_resource_id  = azurerm_log_analytics_workspace.pu.id
}

resource "azurerm_monitor_private_link_scoped_service" "dce" {
  name                = "dce-bb-pu-weu"
  resource_group_name = var.resource_group_name
  scope_name          = azurerm_monitor_private_link_scope.pu.name
  linked_resource_id  = azurerm_monitor_data_collection_endpoint.pu.id
}

resource "azurerm_private_endpoint" "ampls" {
  name                          = "pe-ampls-bb-pu-weu"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  subnet_id                     = var.private_endpoint_subnet_id
  custom_network_interface_name = "pe-ampls-bb-pu-weu-nic"
  tags                          = var.tags

  private_service_connection {
    name                           = "ampls"
    private_connection_resource_id = azurerm_monitor_private_link_scope.pu.id
    subresource_names              = ["azuremonitor"]
    is_manual_connection           = false
  }

  private_dns_zone_group {
    name                 = "default"
    private_dns_zone_ids = local.ampls_zone_ids
  }

  depends_on = [
    azurerm_monitor_private_link_scoped_service.workspace,
    azurerm_monitor_private_link_scoped_service.dce,
  ]
}

resource "azurerm_monitor_data_collection_rule" "syslog" {
  name                        = "dcr-bb-pu-fortigate-syslog"
  resource_group_name         = var.resource_group_name
  location                    = var.location
  kind                        = "Linux"
  data_collection_endpoint_id = azurerm_monitor_data_collection_endpoint.pu.id
  tags                        = var.tags

  destinations {
    log_analytics {
      name                  = "law-pu"
      workspace_resource_id = azurerm_log_analytics_workspace.pu.id
    }
  }

  data_flow {
    streams      = ["Microsoft-Syslog"]
    destinations = ["law-pu"]
  }

  data_sources {
    syslog {
      name           = "fortigate"
      streams        = ["Microsoft-Syslog"]
      facility_names = ["*"]
      log_levels     = ["*"]
    }
  }
}

resource "azurerm_role_assignment" "readers" {
  for_each             = toset(var.reader_principal_ids)
  scope                = azurerm_log_analytics_workspace.pu.id
  role_definition_name = "Log Analytics Reader"
  principal_id         = each.value
}

# ---------------------------------------------------------------- Collector subnet controls

resource "azurerm_network_security_group" "collector" {
  name                = "nsg-snet-pu-log-fwd"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  security_rule {
    name                       = "allow-fortigate-syslog-tls"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "6514"
    source_address_prefixes    = var.syslog_source_cidrs
    destination_address_prefix = var.collector_ip
  }

  dynamic "security_rule" {
    for_each = var.bastion_cidr == null ? [] : [var.bastion_cidr]
    content {
      name                       = "allow-bastion-ssh"
      priority                   = 110
      direction                  = "Inbound"
      access                     = "Allow"
      protocol                   = "Tcp"
      source_port_range          = "*"
      destination_port_range     = "22"
      source_address_prefix      = security_rule.value
      destination_address_prefix = var.collector_ip
    }
  }

  security_rule {
    name                       = "deny-vnet"
    priority                   = 4000
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "*"
    source_address_prefix      = "VirtualNetwork"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "collector" {
  subnet_id                 = var.collector_subnet_id
  network_security_group_id = azurerm_network_security_group.collector.id
}

resource "azurerm_route_table" "collector" {
  name                          = "rt-snet-pu-log-fwd"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  bgp_route_propagation_enabled = false
  tags                          = var.tags

  route {
    name                   = "default-via-pair-b"
    address_prefix         = "0.0.0.0/0"
    next_hop_type          = "VirtualAppliance"
    next_hop_in_ip_address = var.egress_next_hop
  }
}

resource "azurerm_subnet_route_table_association" "collector" {
  subnet_id      = var.collector_subnet_id
  route_table_id = azurerm_route_table.collector.id
}

# ---------------------------------------------------------------- Collector VM

resource "tls_private_key" "collector" {
  algorithm = "ED25519"
}

resource "azurerm_network_interface" "collector" {
  name                = "nic-vm-bb-pu-logfwd"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  ip_configuration {
    name                          = "ipconfig1"
    subnet_id                     = var.collector_subnet_id
    private_ip_address_allocation = "Static"
    private_ip_address            = var.collector_ip
  }
}

resource "azurerm_linux_virtual_machine" "collector" {
  name                            = "vm-bb-pu-logfwd"
  resource_group_name             = var.resource_group_name
  location                        = var.location
  size                            = var.collector_vm_size
  admin_username                  = "logadmin"
  disable_password_authentication = true
  network_interface_ids           = [azurerm_network_interface.collector.id]
  custom_data                     = base64encode(file("${path.module}/cloud-init.yaml"))
  tags                            = var.tags

  admin_ssh_key {
    username   = "logadmin"
    public_key = tls_private_key.collector.public_key_openssh
  }

  identity {
    type = "SystemAssigned"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
  }

  boot_diagnostics {}

  depends_on = [
    azurerm_subnet_route_table_association.collector,
    azurerm_subnet_network_security_group_association.collector,
  ]
}

resource "azurerm_virtual_machine_extension" "ama" {
  name                       = "AzureMonitorLinuxAgent"
  virtual_machine_id         = azurerm_linux_virtual_machine.collector.id
  publisher                  = "Microsoft.Azure.Monitor"
  type                       = "AzureMonitorLinuxAgent"
  type_handler_version       = "1.0"
  auto_upgrade_minor_version = true
  automatic_upgrade_enabled  = true
  tags                       = var.tags

  depends_on = [azurerm_private_endpoint.ampls]
}

# The DCE association must be named configurationAccessEndpoint.
resource "azurerm_monitor_data_collection_rule_association" "dce" {
  name                        = "configurationAccessEndpoint"
  target_resource_id          = azurerm_linux_virtual_machine.collector.id
  data_collection_endpoint_id = azurerm_monitor_data_collection_endpoint.pu.id
}

resource "azurerm_monitor_data_collection_rule_association" "dcr" {
  name                    = "fortigate-syslog"
  target_resource_id      = azurerm_linux_virtual_machine.collector.id
  data_collection_rule_id = azurerm_monitor_data_collection_rule.syslog.id
}

output "workspace_id" {
  value = azurerm_log_analytics_workspace.pu.id
}

output "collector_ip" {
  value = var.collector_ip
}

output "collector_ssh_private_key" {
  value     = tls_private_key.collector.private_key_openssh
  sensitive = true
}
