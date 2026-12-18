# Spoke 2 compute (spec 7.2): private AKS with Azure CNI Overlay + Cilium,
# Workload Identity, egress through the hub NVA (userDefinedRouting),
# ACR Premium behind a Private Endpoint, optional Batch account.
#
# Not yet here: Batch pools, Azure ML workspace, KEDA scalers, Ratify.

terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
    }
  }
}

variable "unique" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "resource_group_id" {
  description = "Spoke 2 resource group (holds the VNet and route tables); the AKS identity gets Network Contributor here."
  type        = string
}

variable "location" {
  type = string
}

variable "node_subnet_id" {
  type = string
}

variable "private_endpoint_subnet_id" {
  type = string
}

variable "private_dns_zone_ids" {
  description = "Zone name => ID (Team domain)."
  type        = map(string)
}

variable "aks" {
  type = object({
    kubernetes_version = optional(string)
    sku_tier           = string # Free (lab) or Standard (prod)
    zones              = list(string)
    system_vm_size     = string
    system_node_count  = number
    stream_vm_size     = string
    stream_max_count   = number
    apps_vm_size       = string
    apps_min_count     = number
    apps_max_count     = number
    pod_cidr           = string
    service_cidr       = string
    dns_service_ip     = string
  })
}

variable "enable_batch" {
  type    = bool
  default = false
}

variable "tags" {
  type    = map(string)
  default = {}
}

data "azurerm_client_config" "current" {}

locals {
  aks_zone_name   = "privatelink.${var.location}.azmk8s.io"
  acr_zone_name   = "privatelink.azurecr.io"
  batch_zone_name = "privatelink.batch.azure.com"
}

# ---------------------------------------------------------------- Identity

resource "azurerm_user_assigned_identity" "aks" {
  name                = "id-aks-bb-${var.unique}"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

resource "azurerm_role_assignment" "aks_network" {
  scope                = var.resource_group_id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.aks.principal_id
}

resource "azurerm_role_assignment" "aks_dns" {
  scope                = var.private_dns_zone_ids[local.aks_zone_name]
  role_definition_name = "Private DNS Zone Contributor"
  principal_id         = azurerm_user_assigned_identity.aks.principal_id
}

# ---------------------------------------------------------------- AKS

resource "azurerm_kubernetes_cluster" "this" {
  name                      = "aks-bb-${var.unique}"
  resource_group_name       = var.resource_group_name
  location                  = var.location
  dns_prefix                = "aks-bb-${var.unique}"
  kubernetes_version        = var.aks.kubernetes_version
  sku_tier                  = var.aks.sku_tier
  private_cluster_enabled   = true
  private_dns_zone_id       = var.private_dns_zone_ids[local.aks_zone_name]
  oidc_issuer_enabled       = true
  workload_identity_enabled = true
  azure_policy_enabled      = true
  local_account_disabled    = true
  tags                      = var.tags

  default_node_pool {
    name                         = "npsystem"
    vm_size                      = var.aks.system_vm_size
    node_count                   = var.aks.system_node_count
    zones                        = var.aks.zones
    vnet_subnet_id               = var.node_subnet_id
    only_critical_addons_enabled = true
    temporary_name_for_rotation  = "nptmp"
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.aks.id]
  }

  azure_active_directory_role_based_access_control {
    azure_rbac_enabled = true
    tenant_id          = data.azurerm_client_config.current.tenant_id
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_data_plane  = "cilium"
    network_policy      = "cilium"
    pod_cidr            = var.aks.pod_cidr
    service_cidr        = var.aks.service_cidr
    dns_service_ip      = var.aks.dns_service_ip
    outbound_type       = "userDefinedRouting"
    load_balancer_sku   = "standard"
  }

  depends_on = [
    azurerm_role_assignment.aks_network,
    azurerm_role_assignment.aks_dns,
  ]
}

# npstream: Protobuf decoder, ADX queued writer, ONNX virtual sensors (0 -> N).
resource "azurerm_kubernetes_cluster_node_pool" "stream" {
  name                  = "npstream"
  kubernetes_cluster_id = azurerm_kubernetes_cluster.this.id
  vm_size               = var.aks.stream_vm_size
  zones                 = var.aks.zones
  vnet_subnet_id        = var.node_subnet_id
  auto_scaling_enabled  = true
  min_count             = 0
  max_count             = var.aks.stream_max_count
  node_labels           = { workload = "stream" }
  tags                  = var.tags
}

# npapps: strategy APIs, Service Bus orchestrator, urgent AKS Jobs, Grafana.
resource "azurerm_kubernetes_cluster_node_pool" "apps" {
  name                  = "npapps"
  kubernetes_cluster_id = azurerm_kubernetes_cluster.this.id
  vm_size               = var.aks.apps_vm_size
  zones                 = var.aks.zones
  vnet_subnet_id        = var.node_subnet_id
  auto_scaling_enabled  = true
  min_count             = var.aks.apps_min_count
  max_count             = var.aks.apps_max_count
  node_labels           = { workload = "apps" }
  tags                  = var.tags
}

# ---------------------------------------------------------------- ACR

resource "azurerm_container_registry" "this" {
  name                          = "acrbb${var.unique}"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  sku                           = "Premium" # Private Link needs Premium
  admin_enabled                 = false
  public_network_access_enabled = false
  zone_redundancy_enabled       = length(var.aks.zones) > 1
  tags                          = var.tags
}

resource "azurerm_role_assignment" "aks_acr_pull" {
  scope                = azurerm_container_registry.this.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_kubernetes_cluster.this.kubelet_identity[0].object_id
}

module "pe_acr" {
  source               = "../private-endpoint"
  name                 = "pe-${azurerm_container_registry.this.name}"
  resource_group_name  = var.resource_group_name
  location             = var.location
  subnet_id            = var.private_endpoint_subnet_id
  target_resource_id   = azurerm_container_registry.this.id
  subresource_names    = ["registry"]
  private_dns_zone_ids = contains(keys(var.private_dns_zone_ids), local.acr_zone_name) ? [var.private_dns_zone_ids[local.acr_zone_name]] : []
  tags                 = var.tags
}

# ---------------------------------------------------------------- Batch (massive Monte Carlo sweeps)

resource "azurerm_batch_account" "this" {
  count                         = var.enable_batch ? 1 : 0
  name                          = "batchbb${var.unique}"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  pool_allocation_mode          = "BatchService"
  public_network_access_enabled = false
  tags                          = var.tags

  identity {
    type = "SystemAssigned"
  }
}

module "pe_batch" {
  count                = var.enable_batch ? 1 : 0
  source               = "../private-endpoint"
  name                 = "pe-${azurerm_batch_account.this[0].name}"
  resource_group_name  = var.resource_group_name
  location             = var.location
  subnet_id            = var.private_endpoint_subnet_id
  target_resource_id   = azurerm_batch_account.this[0].id
  subresource_names    = ["batchAccount"]
  private_dns_zone_ids = contains(keys(var.private_dns_zone_ids), local.batch_zone_name) ? [var.private_dns_zone_ids[local.batch_zone_name]] : []
  tags                 = var.tags
}

output "aks_id" {
  value = azurerm_kubernetes_cluster.this.id
}

output "aks_oidc_issuer_url" {
  value = azurerm_kubernetes_cluster.this.oidc_issuer_url
}

output "acr_login_server" {
  value = azurerm_container_registry.this.login_server
}
