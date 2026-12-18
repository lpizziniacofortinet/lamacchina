# LAB: the full topology of spec v1.6 in ONE subscription, downsized.
# Single FortiGate per hub (PAYG, Standard_F2s_v2, 2 NICs), Event Hubs
# Standard, ADX Dev SKU, small AKS, no ExpressRoute, no Route Server,
# no Bastion, no Service Bus (Premium only), no Sentinel.
# Flip the flags below to switch individual pieces on.

variable "subscription_id" {
  description = "The single lab subscription."
  type        = string
}

variable "admin_object_id" {
  description = "Optional Entra object ID for SQL admin / Key Vault Administrator (defaults to the caller)."
  type        = string
  default     = null
}

provider "azurerm" {
  alias               = "lab"
  subscription_id     = var.subscription_id
  storage_use_azuread = true

  features {
    resource_group {
      prevent_deletion_if_contains_resources = false
    }
    key_vault {
      purge_soft_delete_on_destroy = true
    }
  }
}

module "la_macchina" {
  source = "../../modules/stack"

  # One subscription plays every role in the lab.
  providers = {
    azurerm.connectivity = azurerm.lab
    azurerm.management   = azurerm.lab
    azurerm.data         = azurerm.lab
    azurerm.compute      = azurerm.lab
    azurerm.pu           = azurerm.lab
  }

  environment     = "lab"
  admin_object_id = var.admin_object_id

  governance = {
    create_management_groups   = false
    enforce_tags_and_locations = false # audit only in the lab
  }

  team_hub = {
    enable_route_server         = false # ~0.45 USD/h; set true to test Pair A <-> Route Server BGP
    enable_expressroute_gateway = false # no circuit in a lab
    enable_bastion              = false
    bastion_sku                 = "Basic"
  }

  pu_hub = {
    enable_bastion = false
    bastion_sku    = "Basic"
  }

  fortigate_team = {
    instance_count           = 1
    vm_size                  = "Standard_F2s_v2"
    dedicated_sync_mgmt_nics = false # F2s_v2 has only 2 NICs
    accelerated_networking   = false
    accept_marketplace_terms = true # once per subscription
    lab_allow_spoke_egress   = true
  }

  fortigate_pu = {
    instance_count           = 1
    vm_size                  = "Standard_F2s_v2"
    dedicated_sync_mgmt_nics = false
    accelerated_networking   = false
    accept_marketplace_terms = false # same subscription as Pair A: terms already accepted
    lab_allow_spoke_egress   = true
  }

  chassis_data = {
    event_hubs_sku      = "Standard"
    event_hubs_capacity = 1
    service_bus_units   = null # Service Bus Private Link needs Premium (~650 USD/month)
    adx_sku             = "Dev(No SLA)_Standard_E2a_v4"
    adx_capacity        = 1
    adx_zones           = []
    storage_replication = "LRS"
    sql_sku             = "Basic"
    sql_zone_redundant  = false
    kv_purge_protection = false
  }

  pu_data = {
    event_hubs_sku      = "Standard"
    event_hubs_capacity = 1
    adx_sku             = "Dev(No SLA)_Standard_E2a_v4"
    adx_capacity        = 1
    adx_zones           = []
    storage_replication = "LRS"
    kv_purge_protection = false
  }

  aks = {
    sku_tier          = "Free"
    zones             = ["1", "2", "3"]
    system_vm_size    = "Standard_D2ds_v5"
    system_node_count = 1
    stream_vm_size    = "Standard_F4s_v2"
    stream_max_count  = 2
    apps_vm_size      = "Standard_D2ds_v5"
    apps_min_count    = 1
    apps_max_count    = 2
  }

  enable_batch = false
  enable_avd   = true # control-plane objects only, no session hosts yet

  # IPsec with a generated PSK (terraform output -raw ipsec_psk). Set the
  # peer IPs to bring up the HQ / PU HQ test tunnels.
  fortios = {
    ipsec_auth = "psk"
  }

  management = {
    enable_sentinel   = false
    retention_in_days = 30
    daily_quota_gb    = 1
  }
}

output "la_macchina" {
  value = {
    team_hub                = module.la_macchina.team_hub
    pu_hub                  = module.la_macchina.pu_hub
    chassis_kafka_bootstrap = module.la_macchina.chassis_kafka_bootstrap
    pu_kafka_bootstrap      = module.la_macchina.pu_kafka_bootstrap
  }
}

output "ipsec_psk" {
  value     = module.la_macchina.ipsec_psk
  sensitive = true
}

output "fortigate_configs" {
  value     = module.la_macchina.fortigate_configs
  sensitive = true
}

output "fortigate_admin_passwords" {
  value     = module.la_macchina.fortigate_admin_passwords
  sensitive = true
}
