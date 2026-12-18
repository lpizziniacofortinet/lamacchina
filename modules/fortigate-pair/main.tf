# FortiGate-VM pair behind an External LB (IPsec, UDP 500/4500) and an
# Internal LB with HA Ports (next hop for spoke UDRs). Spec section 6.3.
#
# custom_data carries the full FortiOS config: a generic day-0 bootstrap
# (interfaces, static routes, FGSP, base BGP, syslog) plus the pair-specific
# day-1 config passed in extra_config (addresses, IPsec, BGP policy,
# firewall policies). Later changes are meant for the fortios provider:
# cloud-init only runs at first boot.

terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
    }
    random = {
      source = "hashicorp/random"
    }
  }
}

locals {
  instances = { for i in range(var.instance_count) : tostring(i) => i }

  trust_gw = cidrhost(var.subnets.trust_cidr, 1)

  # Full FortiOS config per instance: day-0 bootstrap + day-1 extra_config.
  # Comment lines are removed so FortiOS only receives CLI commands.
  fortios_config = {
    for k, i in local.instances : k => join("\n", [
      for line in split("\n", templatefile("${path.module}/bootstrap.tftpl", {
        hostname   = "${var.name}-${i + 1}"
        trust_ip   = var.private_ips.trust[i]
        trust_mask = cidrnetmask(var.subnets.trust_cidr)
        trust_gw   = local.trust_gw
        dedicated  = var.dedicated_sync_mgmt_nics
        sync_ip    = var.dedicated_sync_mgmt_nics ? var.private_ips.sync[i] : ""
        sync_mask  = var.dedicated_sync_mgmt_nics ? cidrnetmask(var.subnets.sync_cidr) : ""
        mgmt_ip    = var.dedicated_sync_mgmt_nics ? var.private_ips.mgmt[i] : ""
        mgmt_mask  = var.dedicated_sync_mgmt_nics ? cidrnetmask(var.subnets.mgmt_cidr) : ""
        member_id  = i + 1
        # FGSP peer: the other instance's sync IP (or trust IP when there is no sync NIC).
        peer_sync_ip = var.instance_count == 2 ? (
          var.dedicated_sync_mgmt_nics ? var.private_ips.sync[1 - i] : var.private_ips.trust[1 - i]
        ) : ""
        internal_cidrs        = var.internal_cidrs
        bgp_asn               = var.bgp_asn
        route_server_peer_ips = var.route_server_peer_ips
        advertised            = var.bgp_advertised_prefixes
        lab_egress            = var.lab_allow_spoke_egress
        syslog_server         = var.syslog_server
        extra_config          = var.extra_config
      })) : line if !startswith(trimspace(line), "#")
    ])
  }
}

resource "azurerm_marketplace_agreement" "fortigate" {
  count     = var.accept_marketplace_terms ? 1 : 0
  publisher = var.image.publisher
  offer     = var.image.offer
  plan      = var.image.sku
}

resource "random_password" "admin" {
  length           = 24
  special          = true
  override_special = "!@#%^*-_=+"
}

# ---------------------------------------------------------------- NICs

resource "azurerm_network_interface" "untrust" {
  for_each                       = local.instances
  name                           = "${var.name}-${each.value + 1}-port1"
  resource_group_name            = var.resource_group_name
  location                       = var.location
  ip_forwarding_enabled          = true
  accelerated_networking_enabled = var.accelerated_networking
  tags                           = var.tags

  ip_configuration {
    name                          = "ipconfig1"
    subnet_id                     = var.subnets.untrust_id
    private_ip_address_allocation = "Static"
    private_ip_address            = var.private_ips.untrust[each.value]
  }
}

resource "azurerm_network_interface" "trust" {
  for_each                       = local.instances
  name                           = "${var.name}-${each.value + 1}-port2"
  resource_group_name            = var.resource_group_name
  location                       = var.location
  ip_forwarding_enabled          = true
  accelerated_networking_enabled = var.accelerated_networking
  tags                           = var.tags

  ip_configuration {
    name                          = "ipconfig1"
    subnet_id                     = var.subnets.trust_id
    private_ip_address_allocation = "Static"
    private_ip_address            = var.private_ips.trust[each.value]
  }
}

resource "azurerm_network_interface" "sync" {
  for_each                       = var.dedicated_sync_mgmt_nics ? local.instances : {}
  name                           = "${var.name}-${each.value + 1}-port3"
  resource_group_name            = var.resource_group_name
  location                       = var.location
  accelerated_networking_enabled = var.accelerated_networking
  tags                           = var.tags

  ip_configuration {
    name                          = "ipconfig1"
    subnet_id                     = var.subnets.sync_id
    private_ip_address_allocation = "Static"
    private_ip_address            = var.private_ips.sync[each.value]
  }
}

resource "azurerm_network_interface" "mgmt" {
  for_each                       = var.dedicated_sync_mgmt_nics ? local.instances : {}
  name                           = "${var.name}-${each.value + 1}-port4"
  resource_group_name            = var.resource_group_name
  location                       = var.location
  accelerated_networking_enabled = var.accelerated_networking
  tags                           = var.tags

  ip_configuration {
    name                          = "ipconfig1"
    subnet_id                     = var.subnets.mgmt_id
    private_ip_address_allocation = "Static"
    private_ip_address            = var.private_ips.mgmt[each.value]
  }
}

# ---------------------------------------------------------------- VMs

resource "azurerm_linux_virtual_machine" "fgt" {
  for_each                        = local.instances
  name                            = "${var.name}-${each.value + 1}"
  resource_group_name             = var.resource_group_name
  location                        = var.location
  size                            = var.vm_size
  zone                            = var.zones[each.value]
  admin_username                  = var.admin_username
  admin_password                  = random_password.admin.result
  disable_password_authentication = false
  tags                            = var.tags

  network_interface_ids = compact([
    azurerm_network_interface.untrust[each.key].id,
    azurerm_network_interface.trust[each.key].id,
    var.dedicated_sync_mgmt_nics ? azurerm_network_interface.sync[each.key].id : "",
    var.dedicated_sync_mgmt_nics ? azurerm_network_interface.mgmt[each.key].id : "",
  ])

  source_image_reference {
    publisher = var.image.publisher
    offer     = var.image.offer
    sku       = var.image.sku
    version   = var.image.version
  }

  plan {
    publisher = var.image.publisher
    product   = var.image.offer
    name      = var.image.sku
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Premium_LRS"
  }

  boot_diagnostics {}

  custom_data = base64encode(local.fortios_config[each.key])

  depends_on = [azurerm_marketplace_agreement.fortigate]
}

# ---------------------------------------------------------------- External LB (IPsec)

resource "azurerm_public_ip" "elb" {
  name                = "${var.name}-elb-pip"
  resource_group_name = var.resource_group_name
  location            = var.location
  allocation_method   = "Static"
  sku                 = "Standard"
  zones               = ["1", "2", "3"]
  tags                = var.tags
}

resource "azurerm_lb" "external" {
  name                = "${var.name}-elb"
  resource_group_name = var.resource_group_name
  location            = var.location
  sku                 = "Standard"
  tags                = var.tags

  frontend_ip_configuration {
    name                 = "public"
    public_ip_address_id = azurerm_public_ip.elb.id
  }
}

resource "azurerm_lb_backend_address_pool" "external" {
  name            = "fgt-port1"
  loadbalancer_id = azurerm_lb.external.id
}

resource "azurerm_network_interface_backend_address_pool_association" "external" {
  for_each                = local.instances
  network_interface_id    = azurerm_network_interface.untrust[each.key].id
  ip_configuration_name   = "ipconfig1"
  backend_address_pool_id = azurerm_lb_backend_address_pool.external.id
}

resource "azurerm_lb_probe" "external" {
  name                = "fgt-probe-8008"
  loadbalancer_id     = azurerm_lb.external.id
  protocol            = "Http"
  port                = 8008
  request_path        = "/"
  interval_in_seconds = 5
}

resource "azurerm_lb_rule" "ike" {
  for_each = {
    ike   = 500
    nat_t = 4500
  }
  name                           = "udp-${each.value}"
  loadbalancer_id                = azurerm_lb.external.id
  protocol                       = "Udp"
  frontend_port                  = each.value
  backend_port                   = each.value
  frontend_ip_configuration_name = "public"
  backend_address_pool_ids       = [azurerm_lb_backend_address_pool.external.id]
  probe_id                       = azurerm_lb_probe.external.id
  # Floating IP off: IKE sees the ELB as NAT and moves to UDP 4500 (NAT-T).
  floating_ip_enabled     = false
  disable_outbound_snat   = true
  load_distribution       = "SourceIP"
  idle_timeout_in_minutes = 4
}

resource "azurerm_lb_outbound_rule" "egress" {
  name                     = "fgt-egress"
  loadbalancer_id          = azurerm_lb.external.id
  protocol                 = "All"
  backend_address_pool_id  = azurerm_lb_backend_address_pool.external.id
  allocated_outbound_ports = 8000

  frontend_ip_configuration {
    name = "public"
  }
}

# ---------------------------------------------------------------- Internal LB (HA Ports)

resource "azurerm_lb" "internal" {
  name                = "${var.name}-ilb"
  resource_group_name = var.resource_group_name
  location            = var.location
  sku                 = "Standard"
  tags                = var.tags

  frontend_ip_configuration {
    name                          = "trust"
    subnet_id                     = var.subnets.trust_id
    private_ip_address_allocation = "Static"
    private_ip_address            = var.ilb_frontend_ip
    zones                         = ["1", "2", "3"]
  }
}

resource "azurerm_lb_backend_address_pool" "internal" {
  name            = "fgt-port2"
  loadbalancer_id = azurerm_lb.internal.id
}

resource "azurerm_network_interface_backend_address_pool_association" "internal" {
  for_each                = local.instances
  network_interface_id    = azurerm_network_interface.trust[each.key].id
  ip_configuration_name   = "ipconfig1"
  backend_address_pool_id = azurerm_lb_backend_address_pool.internal.id
}

resource "azurerm_lb_probe" "internal" {
  name                = "fgt-probe-8008"
  loadbalancer_id     = azurerm_lb.internal.id
  protocol            = "Http"
  port                = 8008
  request_path        = "/"
  interval_in_seconds = 5
}

resource "azurerm_lb_rule" "ha_ports" {
  name                           = "ha-ports"
  loadbalancer_id                = azurerm_lb.internal.id
  protocol                       = "All"
  frontend_port                  = 0
  backend_port                   = 0
  frontend_ip_configuration_name = "trust"
  backend_address_pool_ids       = [azurerm_lb_backend_address_pool.internal.id]
  probe_id                       = azurerm_lb_probe.internal.id
  floating_ip_enabled            = false
  load_distribution              = "Default"
}
