# Full LA MACCHINA Azure footprint, composed from the smaller modules.
# environments/lab and environments/prod call this module with different
# sizing and subscription mappings. The IP plan is the one from spec v1.6
# section 3.1 and is identical in both environments.

terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
      configuration_aliases = [
        azurerm.connectivity,
        azurerm.management,
        azurerm.data,
        azurerm.compute,
        azurerm.pu,
      ]
    }
    random = {
      source = "hashicorp/random"
    }
    tls = {
      source = "hashicorp/tls"
    }
  }
}

data "azurerm_client_config" "current" {
  provider = azurerm.connectivity
}

data "azurerm_client_config" "pu" {
  provider = azurerm.pu
}

resource "random_password" "ipsec_psk" {
  length  = 40
  special = false
}

resource "random_string" "unique" {
  length  = 5
  upper   = false
  special = false
  numeric = true
}

locals {
  env    = var.environment
  unique = random_string.unique.result
  admin  = coalesce(var.admin_object_id, data.azurerm_client_config.current.object_id)

  # ------------------------------------------------------------ IP plan (spec 3.1)
  ip = {
    team_hub      = "10.100.0.0/22"
    spoke_data    = "10.100.16.0/20"
    spoke_compute = "10.100.32.0/20"
    spoke_pu      = "10.100.48.0/22"
    pu_hub        = "10.100.52.0/23" # v1.6: /23 (Bastion, log collector, AMPLS PE)
    hq            = "10.20.0.0/16"
    trackside_ch  = "10.10.10.0/24"
    trackside_pu  = "10.10.20.0/24"
  }

  pair_a_ilb  = "10.100.0.196"
  pair_b_ilb  = "10.100.52.68"
  team_dns_ip = "10.100.1.68"
  pu_dns_ip   = "10.100.52.164"
  pu_log_ip   = "10.100.53.4"

  # ------------------------------------------------------------ FortiOS day-1 (spec 6.5)
  fortios_pair_a = templatefile("${path.module}/fortios/pair-a.conf.tftpl", {
    location    = var.location
    auth        = var.fortios.ipsec_auth
    psk         = random_password.ipsec_psk.result
    local_cert  = var.fortios.local_cert_team
    peer_ca     = var.fortios.peer_ca
    hq_peer_ip  = var.fortios.hq_ipsec_peer_ip
    ilb_ip      = local.pair_a_ilb
    rs_peer_ips = module.hub_team.route_server_ips
  })

  fortios_pair_b = templatefile("${path.module}/fortios/pair-b.conf.tftpl", {
    auth          = var.fortios.ipsec_auth
    psk           = random_password.ipsec_psk.result
    local_cert    = var.fortios.local_cert_pu
    peer_ca       = var.fortios.peer_ca
    pu_hq_peer_ip = var.fortios.pu_hq_ipsec_peer_ip
  })

  # ------------------------------------------------------------ Tags (spec 10.1)
  base_tags = {
    Environment    = local.env
    Owner          = var.owner
    ManagedBy      = "Terraform"
    Project        = "LA-MACCHINA"
    FIA_AuditScope = local.env == "prod" ? "InScope-Telemetry" : "OutOfScope-NonProd"
  }

  tags_team = merge(local.base_tags, {
    CostCenter         = "CC-4100-TRACKSIDE"
    CostCapBucket      = "TEAM"
    DataClassification = "Confidential-Chassis"
    DevelopmentTeam    = "Soppalco-Racing-Team"
  })

  tags_pu = merge(local.base_tags, {
    CostCenter         = "CC-9000-PU"
    CostCapBucket      = "PU"
    DataClassification = "Confidential-PU"
    DevelopmentTeam    = "PU-Supplier"
  })

  tags_shared = merge(local.base_tags, {
    CostCenter         = "CC-1000-PLATFORM"
    CostCapBucket      = "SHARED_SPLIT"
    DataClassification = "Internal"
    DevelopmentTeam    = "Soppalco-Racing-Team"
  })

  # Team spec 3.2 zones; the PU domain only needs a subset.
  team_zones = [
    "privatelink.servicebus.windows.net",
    "privatelink.${var.location}.kusto.windows.net",
    "privatelink.blob.core.windows.net",
    "privatelink.dfs.core.windows.net",
    "privatelink.database.windows.net",
    "privatelink.vaultcore.azure.net",
    "privatelink.azurecr.io",
    "privatelink.${var.location}.azmk8s.io",
    "privatelink.batch.azure.com",
  ]

  pu_zones = [
    "privatelink.servicebus.windows.net",
    "privatelink.${var.location}.kusto.windows.net",
    "privatelink.blob.core.windows.net",
    "privatelink.dfs.core.windows.net",
    "privatelink.vaultcore.azure.net",
    "privatelink.wvd.microsoft.com",
    # v1.6: Azure Monitor Private Link (AMPLS) for law-bb-pu-weu
    "privatelink.monitor.azure.com",
    "privatelink.oms.opinsights.azure.com",
    "privatelink.ods.opinsights.azure.com",
    "privatelink.agentsvc.azure-automation.net",
  ]
}

# ================================================================ Resource groups

resource "azurerm_resource_group" "hub" {
  provider = azurerm.connectivity
  name     = "rg-bb-hub-weu-${local.env}"
  location = var.location
  tags     = local.tags_team
}

resource "azurerm_resource_group" "dns_team" {
  provider = azurerm.connectivity
  name     = "rg-bb-dns-weu-${local.env}"
  location = var.location
  tags     = local.tags_team
}

resource "azurerm_resource_group" "management" {
  provider = azurerm.management
  name     = "rg-bb-mgmt-weu-${local.env}"
  location = var.location
  tags     = local.tags_shared
}

resource "azurerm_resource_group" "data" {
  provider = azurerm.data
  name     = "rg-bb-data-weu-${local.env}"
  location = var.location
  tags     = local.tags_team
}

resource "azurerm_resource_group" "compute" {
  provider = azurerm.compute
  name     = "rg-bb-compute-weu-${local.env}"
  location = var.location
  tags     = local.tags_team
}

resource "azurerm_resource_group" "pu_hub" {
  provider = azurerm.pu
  name     = "rg-bb-pu-hub-weu-${local.env}"
  location = var.location
  tags     = local.tags_pu
}

resource "azurerm_resource_group" "pu" {
  provider = azurerm.pu
  name     = "rg-bb-pu-weu-${local.env}"
  location = var.location
  tags     = local.tags_pu
}

# ================================================================ Management

module "management" {
  source    = "../management"
  providers = { azurerm = azurerm.management }

  unique              = local.unique
  resource_group_name = azurerm_resource_group.management.name
  location            = var.location
  enable_sentinel     = var.management.enable_sentinel
  retention_in_days   = var.management.retention_in_days
  daily_quota_gb      = var.management.daily_quota_gb
  tags                = local.tags_shared
}

# ================================================================ Team Hub + Pair A

module "hub_team" {
  source    = "../hub"
  providers = { azurerm = azurerm.connectivity }

  name                = "vnet-bb-hub-weu"
  resource_group_name = azurerm_resource_group.hub.name
  location            = var.location
  address_space       = [local.ip.team_hub]

  cidrs = {
    gateway      = "10.100.0.0/26"
    route_server = "10.100.0.64/27"
    nva_untrust  = "10.100.0.128/26"
    nva_trust    = "10.100.0.192/26"
    bastion      = "10.100.1.0/26"
    dns_inbound  = "10.100.1.64/28"
    dns_outbound = "10.100.1.80/28"
    nva_sync     = var.fortigate_team.dedicated_sync_mgmt_nics ? "10.100.1.128/28" : null
    nva_mgmt     = var.fortigate_team.dedicated_sync_mgmt_nics ? "10.100.1.144/28" : null
  }

  dns_inbound_ip              = local.team_dns_ip
  dns_forwarding_rules        = var.team_hub.dns_forwarding_rules
  enable_route_server         = var.team_hub.enable_route_server
  enable_expressroute_gateway = var.team_hub.enable_expressroute_gateway
  gateway_udr_prefixes        = [local.ip.spoke_data, local.ip.spoke_compute]
  enable_bastion              = var.team_hub.enable_bastion
  bastion_sku                 = var.team_hub.bastion_sku

  fortigate = {
    name                     = "fgt-a"
    instance_count           = var.fortigate_team.instance_count
    vm_size                  = var.fortigate_team.vm_size
    zones                    = ["1", "2"]
    dedicated_sync_mgmt_nics = var.fortigate_team.dedicated_sync_mgmt_nics
    accelerated_networking   = var.fortigate_team.accelerated_networking
    accept_marketplace_terms = var.fortigate_team.accept_marketplace_terms
    bgp_asn                  = 65100
    # Nothing originated here: 10.10.10.0/24 is learned from trackside and
    # passed to Route Server by rm-to-rs (fortios/pair-a.conf.tftpl).
    bgp_advertised_prefixes = []
    untrust_ips             = ["10.100.0.132", "10.100.0.133"]
    trust_ips               = ["10.100.0.197", "10.100.0.198"]
    sync_ips                = ["10.100.1.132", "10.100.1.133"]
    mgmt_ips                = ["10.100.1.148", "10.100.1.149"]
    ilb_ip                  = local.pair_a_ilb
    internal_cidrs          = [local.ip.team_hub, local.ip.spoke_data, local.ip.spoke_compute, "168.63.129.16/32"]
    lab_allow_spoke_egress  = var.fortigate_team.lab_allow_spoke_egress
    extra_config            = local.fortios_pair_a
  }

  tags = local.tags_team
}

# ================================================================ PU Hub + Pair B (no Route Server, never peered to the Team hub)

module "hub_pu" {
  source    = "../hub"
  providers = { azurerm = azurerm.pu }

  name                = "vnet-bb-pu-hub-weu"
  resource_group_name = azurerm_resource_group.pu_hub.name
  location            = var.location
  address_space       = [local.ip.pu_hub]

  cidrs = {
    nva_untrust  = "10.100.52.0/26"
    nva_trust    = "10.100.52.64/26"
    nva_sync     = var.fortigate_pu.dedicated_sync_mgmt_nics ? "10.100.52.128/28" : null
    nva_mgmt     = var.fortigate_pu.dedicated_sync_mgmt_nics ? "10.100.52.144/28" : null
    dns_inbound  = "10.100.52.160/28"
    dns_outbound = "10.100.52.176/28"
    bastion      = "10.100.52.192/26" # v1.6: PU Bastion (subnet always created, Bastion itself optional)
  }

  extra_subnets = {
    "snet-pu-log-fwd" = { cidr = "10.100.53.0/28" }
    "snet-pu-hub-pe"  = { cidr = "10.100.53.16/28", private_endpoints = true }
  }

  dns_inbound_ip       = local.pu_dns_ip
  dns_forwarding_rules = var.pu_hub.dns_forwarding_rules
  enable_route_server  = false
  enable_bastion       = var.pu_hub.enable_bastion
  bastion_sku          = var.pu_hub.bastion_sku

  fortigate = {
    name                     = "fgt-pu"
    instance_count           = var.fortigate_pu.instance_count
    vm_size                  = var.fortigate_pu.vm_size
    zones                    = ["1", "2"]
    dedicated_sync_mgmt_nics = var.fortigate_pu.dedicated_sync_mgmt_nics
    accelerated_networking   = var.fortigate_pu.accelerated_networking
    accept_marketplace_terms = var.fortigate_pu.accept_marketplace_terms
    bgp_asn                  = 65101
    bgp_advertised_prefixes  = []
    untrust_ips              = ["10.100.52.4", "10.100.52.5"]
    trust_ips                = ["10.100.52.69", "10.100.52.70"]
    sync_ips                 = ["10.100.52.132", "10.100.52.133"]
    mgmt_ips                 = ["10.100.52.148", "10.100.52.149"]
    ilb_ip                   = local.pair_b_ilb
    internal_cidrs           = [local.ip.pu_hub, local.ip.spoke_pu, "168.63.129.16/32"]
    lab_allow_spoke_egress   = var.fortigate_pu.lab_allow_spoke_egress
    syslog_server            = local.pu_log_ip # FW-11b
    extra_config             = local.fortios_pair_b
  }

  tags = local.tags_pu
}

# ================================================================ Spokes

module "spoke_data" {
  source    = "../spoke-network"
  providers = { azurerm = azurerm.data }

  name                = "vnet-bb-data-weu"
  resource_group_name = azurerm_resource_group.data.name
  location            = var.location
  address_space       = [local.ip.spoke_data]
  dns_servers         = [local.team_dns_ip]

  subnets = {
    "snet-data-pe"      = { cidr = "10.100.16.0/24", private_endpoints = true }
    "snet-data-adx"     = { cidr = "10.100.18.0/24" }
    "snet-data-runners" = { cidr = "10.100.19.0/26" }
  }

  routes = {
    "0.0.0.0/0"     = local.pair_a_ilb
    "10.100.0.0/16" = local.pair_a_ilb
  }

  tags = local.tags_team
}

module "spoke_compute" {
  source    = "../spoke-network"
  providers = { azurerm = azurerm.compute }

  name                = "vnet-bb-aks-weu"
  resource_group_name = azurerm_resource_group.compute.name
  location            = var.location
  address_space       = [local.ip.spoke_compute]
  dns_servers         = [local.team_dns_ip]

  subnets = {
    "snet-aks-nodes"   = { cidr = "10.100.32.0/22" }
    "snet-aks-ilb"     = { cidr = "10.100.36.0/24" }
    "snet-batch-nodes" = { cidr = "10.100.38.0/23" }
    "snet-aml-compute" = { cidr = "10.100.40.0/24" }
    "snet-compute-pe"  = { cidr = "10.100.41.0/24", private_endpoints = true }
  }

  routes = {
    "0.0.0.0/0"     = local.pair_a_ilb
    "10.100.0.0/16" = local.pair_a_ilb
  }

  tags = local.tags_team
}

module "spoke_pu" {
  source    = "../spoke-network"
  providers = { azurerm = azurerm.pu }

  name                = "vnet-bb-pu-weu"
  resource_group_name = azurerm_resource_group.pu.name
  location            = var.location
  address_space       = [local.ip.spoke_pu]
  dns_servers         = [local.pu_dns_ip]

  subnets = {
    "snet-pu-pe" = { cidr = "10.100.48.0/24", private_endpoints = true }
    # v1.6: AVD -> PE traffic inside Spoke 3 goes through Pair B (FW-08).
    "snet-pu-avd" = { cidr = "10.100.49.0/24", extra_routes = { "10.100.48.0/24" = local.pair_b_ilb } }
  }

  # Spec v1.6 6.4: Team/HQ ranges routed to Pair B (no blackholes) so FW-98 logs every probe.
  routes = {
    "0.0.0.0/0"              = local.pair_b_ilb
    (local.ip.team_hub)      = local.pair_b_ilb
    (local.ip.spoke_data)    = local.pair_b_ilb
    (local.ip.spoke_compute) = local.pair_b_ilb
    (local.ip.hq)            = local.pair_b_ilb
    (local.ip.trackside_ch)  = local.pair_b_ilb
  }

  tags = local.tags_pu
}

# ================================================================ Peerings (hub <-> spoke only)

locals {
  team_hub_has_gateway = var.team_hub.enable_expressroute_gateway || var.team_hub.enable_route_server

  team_spokes = {
    data    = { vnet_id = module.spoke_data.vnet_id, vnet_name = module.spoke_data.vnet_name, rg = azurerm_resource_group.data.name }
    compute = { vnet_id = module.spoke_compute.vnet_id, vnet_name = module.spoke_compute.vnet_name, rg = azurerm_resource_group.compute.name }
  }
}

resource "azurerm_virtual_network_peering" "hub_to_data" {
  provider                     = azurerm.connectivity
  name                         = "peer-hub-to-data"
  resource_group_name          = azurerm_resource_group.hub.name
  virtual_network_name         = module.hub_team.vnet_name
  remote_virtual_network_id    = module.spoke_data.vnet_id
  allow_forwarded_traffic      = true
  allow_virtual_network_access = true
  allow_gateway_transit        = local.team_hub_has_gateway
}

resource "azurerm_virtual_network_peering" "data_to_hub" {
  provider                     = azurerm.data
  name                         = "peer-data-to-hub"
  resource_group_name          = azurerm_resource_group.data.name
  virtual_network_name         = module.spoke_data.vnet_name
  remote_virtual_network_id    = module.hub_team.vnet_id
  allow_forwarded_traffic      = true
  allow_virtual_network_access = true
  # Lets the ER gateway advertise the spoke range to HQ. Route tables keep
  # BGP propagation off, so the spoke still forwards everything to Pair A.
  use_remote_gateways = var.team_hub.enable_expressroute_gateway

  depends_on = [azurerm_virtual_network_peering.hub_to_data, module.hub_team]
}

resource "azurerm_virtual_network_peering" "hub_to_compute" {
  provider                     = azurerm.connectivity
  name                         = "peer-hub-to-compute"
  resource_group_name          = azurerm_resource_group.hub.name
  virtual_network_name         = module.hub_team.vnet_name
  remote_virtual_network_id    = module.spoke_compute.vnet_id
  allow_forwarded_traffic      = true
  allow_virtual_network_access = true
  allow_gateway_transit        = local.team_hub_has_gateway
}

resource "azurerm_virtual_network_peering" "compute_to_hub" {
  provider                     = azurerm.compute
  name                         = "peer-compute-to-hub"
  resource_group_name          = azurerm_resource_group.compute.name
  virtual_network_name         = module.spoke_compute.vnet_name
  remote_virtual_network_id    = module.hub_team.vnet_id
  allow_forwarded_traffic      = true
  allow_virtual_network_access = true
  use_remote_gateways          = var.team_hub.enable_expressroute_gateway

  depends_on = [azurerm_virtual_network_peering.hub_to_compute, module.hub_team]
}

resource "azurerm_virtual_network_peering" "puhub_to_pu" {
  provider                     = azurerm.pu
  name                         = "peer-puhub-to-pu"
  resource_group_name          = azurerm_resource_group.pu_hub.name
  virtual_network_name         = module.hub_pu.vnet_name
  remote_virtual_network_id    = module.spoke_pu.vnet_id
  allow_forwarded_traffic      = true
  allow_virtual_network_access = true
}

resource "azurerm_virtual_network_peering" "pu_to_puhub" {
  provider                     = azurerm.pu
  name                         = "peer-pu-to-puhub"
  resource_group_name          = azurerm_resource_group.pu.name
  virtual_network_name         = module.spoke_pu.vnet_name
  remote_virtual_network_id    = module.hub_pu.vnet_id
  allow_forwarded_traffic      = true
  allow_virtual_network_access = true
  use_remote_gateways          = false # spec 3.3: ER GW can never advertise 10.100.48.0/22
}

# ================================================================ Private DNS (split per domain)

module "dns_team" {
  source    = "../private-dns"
  providers = { azurerm = azurerm.connectivity }

  resource_group_name = azurerm_resource_group.dns_team.name
  zone_names          = local.team_zones
  vnet_links = {
    "link-hub"     = module.hub_team.vnet_id
    "link-data"    = module.spoke_data.vnet_id
    "link-compute" = module.spoke_compute.vnet_id
  }
  tags = local.tags_team
}

module "dns_pu" {
  source    = "../private-dns"
  providers = { azurerm = azurerm.pu }

  resource_group_name = azurerm_resource_group.pu_hub.name
  zone_names          = local.pu_zones
  vnet_links = {
    "link-pu-hub" = module.hub_pu.vnet_id
    "link-pu"     = module.spoke_pu.vnet_id
  }
  tags = local.tags_pu
}

# ================================================================ Data platforms

module "data_chassis" {
  source    = "../data-platform"
  providers = { azurerm = azurerm.data }

  suffix                     = "chassis"
  unique                     = local.unique
  resource_group_name        = azurerm_resource_group.data.name
  location                   = var.location
  private_endpoint_subnet_id = module.spoke_data.subnet_ids["snet-data-pe"]
  private_dns_zone_ids       = module.dns_team.zone_ids
  admin_object_id            = local.admin

  event_hubs = {
    sku        = var.chassis_data.event_hubs_sku
    capacity   = var.chassis_data.event_hubs_capacity
    hub_name   = "eh-telemetry-chassis"
    partitions = 32
  }

  service_bus = var.chassis_data.service_bus_units == null ? null : {
    capacity = var.chassis_data.service_bus_units
  }

  adx = {
    sku_name           = var.chassis_data.adx_sku
    capacity           = var.chassis_data.adx_capacity
    zones              = var.chassis_data.adx_zones
    database_name      = "telemetry"
    hot_cache_period   = "P30D"
    soft_delete_period = "P90D"
  }

  storage = {
    replication_type = var.chassis_data.storage_replication
    containers       = ["bronze", "silver", "gold", "fia-audit-logs"]
    worm_container   = "fia-audit-logs"
    worm_days        = 1095
  }

  sql = var.chassis_data.sql_sku == null ? null : {
    sku_name       = var.chassis_data.sql_sku
    zone_redundant = var.chassis_data.sql_zone_redundant
  }

  key_vault_purge_protection = var.chassis_data.kv_purge_protection
  tags                       = local.tags_team
}

module "data_pu" {
  source    = "../data-platform"
  providers = { azurerm = azurerm.pu }

  suffix                     = "pu"
  unique                     = local.unique
  resource_group_name        = azurerm_resource_group.pu.name
  location                   = var.location
  private_endpoint_subnet_id = module.spoke_pu.subnet_ids["snet-pu-pe"]
  private_dns_zone_ids       = module.dns_pu.zone_ids
  admin_object_id            = local.admin

  event_hubs = {
    sku        = var.pu_data.event_hubs_sku
    capacity   = var.pu_data.event_hubs_capacity
    hub_name   = "eh-telemetry-pu"
    partitions = 16
  }

  adx = {
    sku_name           = var.pu_data.adx_sku
    capacity           = var.pu_data.adx_capacity
    zones              = var.pu_data.adx_zones
    database_name      = "pu_telemetry"
    hot_cache_period   = "P30D"
    soft_delete_period = "P90D"
  }

  storage = {
    replication_type = var.pu_data.storage_replication
    containers       = ["bronze", "silver", "gold"]
  }

  key_vault_purge_protection = var.pu_data.kv_purge_protection
  tags                       = local.tags_pu
}

# ================================================================ Compute (Spoke 2)

module "aks" {
  source    = "../aks-platform"
  providers = { azurerm = azurerm.compute }

  unique                     = local.unique
  resource_group_name        = azurerm_resource_group.compute.name
  resource_group_id          = azurerm_resource_group.compute.id
  location                   = var.location
  node_subnet_id             = module.spoke_compute.subnet_ids["snet-aks-nodes"]
  private_endpoint_subnet_id = module.spoke_compute.subnet_ids["snet-compute-pe"]
  private_dns_zone_ids       = module.dns_team.zone_ids
  enable_batch               = var.enable_batch

  aks = merge(var.aks, {
    pod_cidr       = "100.64.0.0/16"
    service_cidr   = "172.16.0.0/16"
    dns_service_ip = "172.16.0.10"
  })

  tags = local.tags_team

  # AKS nodes need egress through Pair A and DNS through the Team resolver.
  depends_on = [
    module.hub_team,
    module.dns_team,
    azurerm_virtual_network_peering.compute_to_hub,
  ]
}

# ================================================================ AVD (Spoke 3)

module "avd" {
  count     = var.enable_avd ? 1 : 0
  source    = "../avd"
  providers = { azurerm = azurerm.pu }

  resource_group_name        = azurerm_resource_group.pu.name
  location                   = var.location
  private_endpoint_subnet_id = module.spoke_pu.subnet_ids["snet-pu-pe"]
  private_dns_zone_ids       = module.dns_pu.zone_ids
  tags                       = local.tags_pu
}

# ================================================================ PU logging (v1.6, zero L3 bridge)

module "pu_logging" {
  source    = "../pu-logging"
  providers = { azurerm = azurerm.pu }

  unique                     = local.unique
  resource_group_name        = azurerm_resource_group.pu_hub.name
  location                   = var.location
  collector_subnet_id        = module.hub_pu.extra_subnet_ids["snet-pu-log-fwd"]
  collector_ip               = local.pu_log_ip
  private_endpoint_subnet_id = module.hub_pu.extra_subnet_ids["snet-pu-hub-pe"]
  private_dns_zone_ids       = module.dns_pu.zone_ids
  egress_next_hop            = local.pair_b_ilb
  syslog_source_cidrs = compact([
    module.hub_pu.subnet_cidrs.nva_trust,
    module.hub_pu.subnet_cidrs.nva_mgmt,
  ])
  bastion_cidr         = var.pu_hub.enable_bastion ? module.hub_pu.subnet_cidrs.bastion : null
  retention_in_days    = var.management.retention_in_days
  reader_principal_ids = var.pu_log_reader_principal_ids
  tags                 = local.tags_pu
}

# ================================================================ Governance

module "governance" {
  source    = "../governance"
  providers = { azurerm = azurerm.connectivity }

  create_management_groups        = var.governance.create_management_groups
  tenant_root_management_group_id = var.governance.tenant_root_management_group_id
  subscription_placement          = var.governance.subscription_placement
  enforce_tags_and_locations      = var.governance.enforce_tags_and_locations

  # With management groups the baseline and PU peering rules are assigned to
  # mg-blueboar-root / mg-landingzones-partner inside the module. Without
  # them (lab, one subscription) they go on resource groups, so the hub's
  # public IPs and the Team peerings are not caught by spoke/PU rules.
  baseline_scopes = {
    hub      = azurerm_resource_group.hub.id
    dns_team = azurerm_resource_group.dns_team.id
    mgmt     = azurerm_resource_group.management.id
    data     = azurerm_resource_group.data.id
    compute  = azurerm_resource_group.compute.id
    pu_hub   = azurerm_resource_group.pu_hub.id
    pu       = azurerm_resource_group.pu.id
  }

  # Spoke resource groups only: the PU hub (same subscription as Spoke 3)
  # needs public IPs for Pair B's External LB and the PU Bastion.
  deny_public_ip_scopes = {
    data    = azurerm_resource_group.data.id
    compute = azurerm_resource_group.compute.id
    pu      = azurerm_resource_group.pu.id
  }

  pu_peering_scopes = {
    pu_hub = azurerm_resource_group.pu_hub.id
    pu     = azurerm_resource_group.pu.id
  }

  # Policy B2 (v1.6): Team resource groups / MGs may not peer into PU.
  team_peering_scopes = {
    hub     = azurerm_resource_group.hub.id
    data    = azurerm_resource_group.data.id
    compute = azurerm_resource_group.compute.id
  }
  pu_subscription_id = var.governance.create_management_groups ? data.azurerm_client_config.pu.subscription_id : null

  pu_allowed_peering_vnet_ids = [module.hub_pu.vnet_id, module.spoke_pu.vnet_id]
}
