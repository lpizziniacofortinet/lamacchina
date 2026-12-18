# PROD: spec v1.6 as written, one subscription per role (spec 6.1).
# Deploying this costs several thousand EUR per month before any race
# traffic. Race-weekend scaling (spec 10.3) is done by pipelines, so the
# capacities below are the Mon-Thu idle baseline.

variable "subscriptions" {
  description = "Subscription GUIDs for each role."
  type = object({
    connectivity = string # sub-bb-connectivity
    management   = string # sub-bb-management
    data         = string # sub-bb-prod-data
    compute      = string # sub-bb-prod-compute
    pu           = string # sub-bb-prod-pu-isolated
  })
}

variable "tenant_root_management_group_id" {
  description = "/providers/Microsoft.Management/managementGroups/<tenant-id>"
  type        = string
}

variable "admin_object_id" {
  description = "Entra group object ID for SQL admin / Key Vault Administrator."
  type        = string
}

variable "hq_dns_servers" {
  description = "Blue Boar HQ AD/DNS servers for *.blueboar.local forwarding."
  type        = list(string)
}

variable "hq_ipsec_peer_ip" {
  description = "Public IP of the Blue Boar HQ FortiGate for the IPsec backup to Pair A."
  type        = string
  default     = ""
}

variable "pu_hq_ipsec_peer_ip" {
  description = "Public IP of the PU supplier HQ gateway (IPsec to Pair B)."
  type        = string
  default     = ""
}

variable "soc_principal_ids" {
  description = "Team SOC group(s) that read law-bb-pu-weu from Sentinel (cross-workspace)."
  type        = list(string)
  default     = []
}

variable "pu_supplier_dns" {
  description = "Optional conditional forwarding for the PU supplier's domain: domain (trailing dot) => DNS IPs."
  type        = map(list(string))
  default     = {}
}

provider "azurerm" {
  alias               = "connectivity"
  subscription_id     = var.subscriptions.connectivity
  storage_use_azuread = true
  features {}
}

provider "azurerm" {
  alias               = "management"
  subscription_id     = var.subscriptions.management
  storage_use_azuread = true
  features {}
}

provider "azurerm" {
  alias               = "data"
  subscription_id     = var.subscriptions.data
  storage_use_azuread = true
  features {}
}

provider "azurerm" {
  alias               = "compute"
  subscription_id     = var.subscriptions.compute
  storage_use_azuread = true
  features {}
}

provider "azurerm" {
  alias               = "pu"
  subscription_id     = var.subscriptions.pu
  storage_use_azuread = true
  features {}
}

module "la_macchina" {
  source = "../../modules/stack"

  providers = {
    azurerm.connectivity = azurerm.connectivity
    azurerm.management   = azurerm.management
    azurerm.data         = azurerm.data
    azurerm.compute      = azurerm.compute
    azurerm.pu           = azurerm.pu
  }

  environment     = "prod"
  admin_object_id = var.admin_object_id

  governance = {
    create_management_groups        = true
    tenant_root_management_group_id = var.tenant_root_management_group_id
    enforce_tags_and_locations      = true
    subscription_placement = {
      (var.subscriptions.connectivity) = "platform"
      (var.subscriptions.management)   = "platform"
      (var.subscriptions.data)         = "team"
      (var.subscriptions.compute)      = "team"
      (var.subscriptions.pu)           = "partner"
    }
  }

  team_hub = {
    enable_route_server         = true
    enable_expressroute_gateway = true
    enable_bastion              = true
    bastion_sku                 = "Premium" # session recording
    dns_forwarding_rules        = { "blueboar.local." = var.hq_dns_servers }
  }

  pu_hub = {
    enable_bastion       = true # v1.6: PU Bastion Standard, break-glass to Pair B
    bastion_sku          = "Standard"
    dns_forwarding_rules = var.pu_supplier_dns
  }

  fortigate_team = {
    instance_count           = 2
    vm_size                  = "Standard_F8s_v2"
    dedicated_sync_mgmt_nics = true
    accelerated_networking   = true
    accept_marketplace_terms = true
    lab_allow_spoke_egress   = false # real policies come from the fortios stage
  }

  fortigate_pu = {
    instance_count = 2
    # Spec v1.6 still says Standard_F4s_v2, but that size allows only 2 NICs
    # and Pair B uses 4 (untrust, trust, sync, mgmt). F8s_v2 is the smallest
    # Fsv2 size with 4.
    vm_size                  = "Standard_F8s_v2"
    dedicated_sync_mgmt_nics = true
    accelerated_networking   = true
    accept_marketplace_terms = true # separate subscription
    lab_allow_spoke_egress   = false
  }

  chassis_data = {
    event_hubs_sku      = "Premium"
    event_hubs_capacity = 1 # idle baseline; 8-16 on race weekends (pipeline)
    service_bus_units   = 1
    adx_sku             = "Standard_L8as_v3"
    adx_capacity        = 2
    adx_zones           = ["1", "2", "3"]
    storage_replication = "GZRS"
    sql_sku             = "GP_Gen5_2"
    sql_zone_redundant  = true
    kv_purge_protection = true
  }

  pu_data = {
    event_hubs_sku      = "Premium"
    event_hubs_capacity = 1
    adx_sku             = "Standard_L8as_v3"
    adx_capacity        = 2
    adx_zones           = ["1", "2", "3"]
    storage_replication = "GZRS"
    kv_purge_protection = true
  }

  aks = {
    sku_tier          = "Standard"
    zones             = ["1", "2", "3"]
    system_vm_size    = "Standard_D4ds_v5"
    system_node_count = 3
    stream_vm_size    = "Standard_F8s_v2"
    stream_max_count  = 12
    apps_vm_size      = "Standard_D8ds_v5"
    apps_min_count    = 1
    apps_max_count    = 6
  }

  enable_batch = true
  enable_avd   = true

  pu_log_reader_principal_ids = var.soc_principal_ids

  # Certificate-based IPsec (spec 5.2: no PSKs in production). Import the
  # local certificates and the internal CA on the FortiGates before the
  # tunnels can come up (see docs/fortigate-config.md).
  fortios = {
    ipsec_auth          = "cert"
    hq_ipsec_peer_ip    = var.hq_ipsec_peer_ip
    pu_hq_ipsec_peer_ip = var.pu_hq_ipsec_peer_ip
  }

  management = {
    enable_sentinel   = true
    retention_in_days = 90
    daily_quota_gb    = -1
  }
}

output "la_macchina" {
  value = {
    team_hub                = module.la_macchina.team_hub
    pu_hub                  = module.la_macchina.pu_hub
    chassis_kafka_bootstrap = module.la_macchina.chassis_kafka_bootstrap
    pu_kafka_bootstrap      = module.la_macchina.pu_kafka_bootstrap
    adx_chassis_uri         = module.la_macchina.adx_chassis_uri
    adx_pu_uri              = module.la_macchina.adx_pu_uri
  }
}

output "fortigate_configs" {
  value     = module.la_macchina.fortigate_configs
  sensitive = true
}

output "fortigate_admin_passwords" {
  value     = module.la_macchina.fortigate_admin_passwords
  sensitive = true
}
