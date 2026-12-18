# Hub VNet used twice (spec v1.6 section 6.3):
#   - Team Hub  (vnet-bb-hub-weu,    sub-bb-connectivity):   Route Server + ER GW + Pair A
#   - PU Hub    (vnet-bb-pu-hub-weu, sub-bb-prod-pu-isolated): Pair B only, no Route Server
# The two hubs are never peered with each other.

terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
    }
  }
}

locals {
  nva_subnets = merge(
    {
      "snet-nva-untrust" = var.cidrs.nva_untrust
      "snet-nva-trust"   = var.cidrs.nva_trust
    },
    var.cidrs.nva_sync == null ? {} : { "snet-nva-fgsp-sync" = var.cidrs.nva_sync },
    var.cidrs.nva_mgmt == null ? {} : { "snet-nva-mgmt" = var.cidrs.nva_mgmt },
  )

  # NSG rules per NVA subnet (spec v1.5+: NSGs on all hub subnets that allow one).
  nsg_rules = {
    "snet-nva-untrust" = [
      { name = "allow-ike", priority = 100, protocol = "Udp", ports = ["500", "4500"], source = "Internet" },
      { name = "allow-lb-probe", priority = 110, protocol = "Tcp", ports = ["8008"], source = "AzureLoadBalancer" },
    ]
    "snet-nva-trust" = [
      { name = "allow-vnet", priority = 100, protocol = "*", ports = ["*"], source = "VirtualNetwork" },
      { name = "allow-lb-probe", priority = 110, protocol = "Tcp", ports = ["8008"], source = "AzureLoadBalancer" },
    ]
    "snet-nva-fgsp-sync" = [
      { name = "allow-sync-peer", priority = 100, protocol = "*", ports = ["*"], source = coalesce(var.cidrs.nva_sync, "0.0.0.0/32") },
      { name = "deny-vnet", priority = 4000, protocol = "*", ports = ["*"], source = "VirtualNetwork", access = "Deny" },
    ]
    "snet-nva-mgmt" = [
      { name = "allow-bastion", priority = 100, protocol = "Tcp", ports = ["22", "443"], source = coalesce(var.cidrs.bastion, "0.0.0.0/32") },
      { name = "deny-vnet", priority = 4000, protocol = "*", ports = ["*"], source = "VirtualNetwork", access = "Deny" },
    ]
  }
}

resource "azurerm_virtual_network" "hub" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  address_space       = var.address_space
  tags                = var.tags
}

# ---------------------------------------------------------------- Subnets

resource "azurerm_subnet" "gateway" {
  count                = var.cidrs.gateway == null ? 0 : 1
  name                 = "GatewaySubnet"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.hub.name
  address_prefixes     = [var.cidrs.gateway]
}

resource "azurerm_subnet" "route_server" {
  count                = var.cidrs.route_server == null ? 0 : 1
  name                 = "RouteServerSubnet"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.hub.name
  address_prefixes     = [var.cidrs.route_server]
}

resource "azurerm_subnet" "bastion" {
  count                = var.cidrs.bastion == null ? 0 : 1
  name                 = "AzureBastionSubnet"
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.hub.name
  address_prefixes     = [var.cidrs.bastion]
}

resource "azurerm_subnet" "nva" {
  for_each                        = local.nva_subnets
  name                            = each.key
  resource_group_name             = var.resource_group_name
  virtual_network_name            = azurerm_virtual_network.hub.name
  address_prefixes                = [each.value]
  default_outbound_access_enabled = false
}

resource "azurerm_subnet" "dns" {
  for_each = {
    "snet-dns-inbound"  = var.cidrs.dns_inbound
    "snet-dns-outbound" = var.cidrs.dns_outbound
  }
  name                 = each.key
  resource_group_name  = var.resource_group_name
  virtual_network_name = azurerm_virtual_network.hub.name
  address_prefixes     = [each.value]

  delegation {
    name = "dnsresolver"
    service_delegation {
      name    = "Microsoft.Network/dnsResolvers"
      actions = ["Microsoft.Network/virtualNetworks/subnets/join/action"]
    }
  }
}

resource "azurerm_subnet" "extra" {
  for_each                          = var.extra_subnets
  name                              = each.key
  resource_group_name               = var.resource_group_name
  virtual_network_name              = azurerm_virtual_network.hub.name
  address_prefixes                  = [each.value.cidr]
  private_endpoint_network_policies = each.value.private_endpoints ? "RouteTableEnabled" : "Disabled"
  default_outbound_access_enabled   = false
}

# ---------------------------------------------------------------- NSGs

resource "azurerm_network_security_group" "nva" {
  for_each            = local.nva_subnets
  name                = "nsg-${each.key}"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  dynamic "security_rule" {
    for_each = local.nsg_rules[each.key]
    content {
      name                       = security_rule.value.name
      priority                   = security_rule.value.priority
      direction                  = "Inbound"
      access                     = try(security_rule.value.access, "Allow")
      protocol                   = security_rule.value.protocol
      source_port_range          = "*"
      destination_port_ranges    = security_rule.value.ports
      source_address_prefix      = security_rule.value.source
      destination_address_prefix = "*"
    }
  }
}

resource "azurerm_subnet_network_security_group_association" "nva" {
  for_each                  = local.nva_subnets
  subnet_id                 = azurerm_subnet.nva[each.key].id
  network_security_group_id = azurerm_network_security_group.nva[each.key].id
}

resource "azurerm_network_security_group" "dns" {
  name                = "nsg-dns-resolver"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags

  security_rule {
    name                       = "allow-dns"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "*"
    source_port_range          = "*"
    destination_port_range     = "53"
    source_address_prefix      = "VirtualNetwork"
    destination_address_prefix = "*"
  }
}

resource "azurerm_subnet_network_security_group_association" "dns" {
  for_each                  = azurerm_subnet.dns
  subnet_id                 = each.value.id
  network_security_group_id = azurerm_network_security_group.dns.id
}

# ---------------------------------------------------------------- Route Server

resource "azurerm_public_ip" "route_server" {
  count               = var.enable_route_server ? 1 : 0
  name                = "${var.name}-rs-pip"
  resource_group_name = var.resource_group_name
  location            = var.location
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = ["1", "2", "3"]
  tags                = var.tags
}

resource "azurerm_route_server" "this" {
  count                            = var.enable_route_server ? 1 : 0
  name                             = "${var.name}-rs"
  resource_group_name              = var.resource_group_name
  location                         = var.location
  sku                              = "Standard"
  public_ip_address_id             = azurerm_public_ip.route_server[0].id
  subnet_id                        = azurerm_subnet.route_server[0].id
  branch_to_branch_traffic_enabled = true
  hub_routing_preference           = "ExpressRoute"
  tags                             = var.tags
}

# ---------------------------------------------------------------- FortiGate pair

module "fortigate" {
  source = "../fortigate-pair"

  name                     = var.fortigate.name
  resource_group_name      = var.resource_group_name
  location                 = var.location
  instance_count           = var.fortigate.instance_count
  zones                    = var.fortigate.zones
  vm_size                  = var.fortigate.vm_size
  dedicated_sync_mgmt_nics = var.fortigate.dedicated_sync_mgmt_nics
  accelerated_networking   = var.fortigate.accelerated_networking
  accept_marketplace_terms = var.fortigate.accept_marketplace_terms

  subnets = {
    untrust_id   = azurerm_subnet.nva["snet-nva-untrust"].id
    untrust_cidr = var.cidrs.nva_untrust
    trust_id     = azurerm_subnet.nva["snet-nva-trust"].id
    trust_cidr   = var.cidrs.nva_trust
    sync_id      = try(azurerm_subnet.nva["snet-nva-fgsp-sync"].id, null)
    sync_cidr    = var.cidrs.nva_sync
    mgmt_id      = try(azurerm_subnet.nva["snet-nva-mgmt"].id, null)
    mgmt_cidr    = var.cidrs.nva_mgmt
  }

  private_ips = {
    untrust = var.fortigate.untrust_ips
    trust   = var.fortigate.trust_ips
    sync    = var.fortigate.sync_ips
    mgmt    = var.fortigate.mgmt_ips
  }

  ilb_frontend_ip         = var.fortigate.ilb_ip
  internal_cidrs          = var.fortigate.internal_cidrs
  bgp_asn                 = var.fortigate.bgp_asn
  route_server_peer_ips   = var.enable_route_server ? tolist(azurerm_route_server.this[0].virtual_router_ips) : []
  bgp_advertised_prefixes = var.fortigate.bgp_advertised_prefixes
  lab_allow_spoke_egress  = var.fortigate.lab_allow_spoke_egress
  syslog_server           = var.fortigate.syslog_server
  extra_config            = var.fortigate.extra_config
  tags                    = var.tags

  depends_on = [azurerm_subnet_network_security_group_association.nva]
}

resource "azurerm_route_server_bgp_connection" "fortigate" {
  for_each        = var.enable_route_server ? toset(slice(var.fortigate.trust_ips, 0, var.fortigate.instance_count)) : toset([])
  name            = "fgt-${replace(each.value, ".", "-")}"
  route_server_id = azurerm_route_server.this[0].id
  peer_asn        = var.fortigate.bgp_asn
  peer_ip         = each.value
}

# ---------------------------------------------------------------- ExpressRoute gateway

resource "azurerm_public_ip" "ergw" {
  count               = var.enable_expressroute_gateway ? 1 : 0
  name                = "${var.name}-ergw-pip"
  resource_group_name = var.resource_group_name
  location            = var.location
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = ["1", "2", "3"]
  tags                = var.tags
}

resource "azurerm_virtual_network_gateway" "er" {
  count               = var.enable_expressroute_gateway ? 1 : 0
  name                = "${var.name}-ergw"
  resource_group_name = var.resource_group_name
  location            = var.location
  type                = "ExpressRoute"
  sku                 = var.expressroute_gateway_sku
  tags                = var.tags

  ip_configuration {
    name                 = "default"
    public_ip_address_id = azurerm_public_ip.ergw[0].id
    subnet_id            = azurerm_subnet.gateway[0].id
  }

  depends_on = [azurerm_route_server.this]
}

# GatewaySubnet UDR (spec v1.5+): HQ traffic arriving on ExpressRoute must
# go through Pair A instead of the built-in peering routes. Never 0.0.0.0/0.
resource "azurerm_route_table" "gateway" {
  count                         = var.cidrs.gateway != null && length(var.gateway_udr_prefixes) > 0 ? 1 : 0
  name                          = "rt-GatewaySubnet"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  bgp_route_propagation_enabled = true
  tags                          = var.tags

  dynamic "route" {
    for_each = toset(var.gateway_udr_prefixes)
    content {
      name                   = "to-${replace(replace(route.value, ".", "-"), "/", "_")}"
      address_prefix         = route.value
      next_hop_type          = "VirtualAppliance"
      next_hop_in_ip_address = var.fortigate.ilb_ip
    }
  }
}

resource "azurerm_subnet_route_table_association" "gateway" {
  count          = length(azurerm_route_table.gateway)
  subnet_id      = azurerm_subnet.gateway[0].id
  route_table_id = azurerm_route_table.gateway[0].id
}

# ---------------------------------------------------------------- Bastion

resource "azurerm_public_ip" "bastion" {
  count               = var.enable_bastion ? 1 : 0
  name                = "${var.name}-bastion-pip"
  resource_group_name = var.resource_group_name
  location            = var.location
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = var.tags
}

resource "azurerm_bastion_host" "this" {
  count                     = var.enable_bastion ? 1 : 0
  name                      = "${var.name}-bastion"
  resource_group_name       = var.resource_group_name
  location                  = var.location
  sku                       = var.bastion_sku
  session_recording_enabled = var.bastion_sku == "Premium"
  tags                      = var.tags

  ip_configuration {
    name                 = "default"
    subnet_id            = azurerm_subnet.bastion[0].id
    public_ip_address_id = azurerm_public_ip.bastion[0].id
  }
}

# ---------------------------------------------------------------- DNS Private Resolver

resource "azurerm_private_dns_resolver" "this" {
  name                = "${var.name}-dnspr"
  resource_group_name = var.resource_group_name
  location            = var.location
  virtual_network_id  = azurerm_virtual_network.hub.id
  tags                = var.tags
}

resource "azurerm_private_dns_resolver_inbound_endpoint" "this" {
  name                    = "inbound"
  private_dns_resolver_id = azurerm_private_dns_resolver.this.id
  location                = var.location
  tags                    = var.tags

  ip_configurations {
    subnet_id                    = azurerm_subnet.dns["snet-dns-inbound"].id
    private_ip_allocation_method = "Static"
    private_ip_address           = var.dns_inbound_ip
  }

  depends_on = [azurerm_subnet_network_security_group_association.dns]
}

resource "azurerm_private_dns_resolver_outbound_endpoint" "this" {
  name                    = "outbound"
  private_dns_resolver_id = azurerm_private_dns_resolver.this.id
  location                = var.location
  subnet_id               = azurerm_subnet.dns["snet-dns-outbound"].id
  tags                    = var.tags
}

resource "azurerm_private_dns_resolver_dns_forwarding_ruleset" "this" {
  count                                      = length(var.dns_forwarding_rules) > 0 ? 1 : 0
  name                                       = "${var.name}-ruleset"
  resource_group_name                        = var.resource_group_name
  location                                   = var.location
  private_dns_resolver_outbound_endpoint_ids = [azurerm_private_dns_resolver_outbound_endpoint.this.id]
  tags                                       = var.tags
}

resource "azurerm_private_dns_resolver_forwarding_rule" "this" {
  for_each                  = var.dns_forwarding_rules
  name                      = replace(trimsuffix(each.key, "."), ".", "-")
  dns_forwarding_ruleset_id = azurerm_private_dns_resolver_dns_forwarding_ruleset.this[0].id
  domain_name               = each.key
  enabled                   = true

  dynamic "target_dns_servers" {
    for_each = each.value
    content {
      ip_address = target_dns_servers.value
      port       = 53
    }
  }
}

resource "azurerm_private_dns_resolver_virtual_network_link" "hub" {
  count                     = length(var.dns_forwarding_rules) > 0 ? 1 : 0
  name                      = "hub"
  dns_forwarding_ruleset_id = azurerm_private_dns_resolver_dns_forwarding_ruleset.this[0].id
  virtual_network_id        = azurerm_virtual_network.hub.id
}
