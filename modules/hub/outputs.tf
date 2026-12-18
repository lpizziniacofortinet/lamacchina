output "vnet_id" {
  value = azurerm_virtual_network.hub.id
}

output "vnet_name" {
  value = azurerm_virtual_network.hub.name
}

output "nva_ilb_ip" {
  description = "Next hop for every spoke route table of this isolation domain."
  value       = module.fortigate.ilb_frontend_ip
}

output "nva_public_ip" {
  description = "IPsec endpoint for trackside and remote sites."
  value       = module.fortigate.public_ip
}

output "fortigate_admin_password" {
  value     = module.fortigate.admin_password
  sensitive = true
}

output "fortigate_rendered_config" {
  value     = module.fortigate.rendered_config
  sensitive = true
}

output "dns_inbound_ip" {
  value = var.dns_inbound_ip
}

output "route_server_ips" {
  value = var.enable_route_server ? tolist(azurerm_route_server.this[0].virtual_router_ips) : []
}

output "has_expressroute_gateway" {
  value = var.enable_expressroute_gateway
}

output "gateway_id" {
  description = "Used for depends_on in spoke peerings that set use_remote_gateways."
  value       = var.enable_expressroute_gateway ? azurerm_virtual_network_gateway.er[0].id : null
}

output "resource_group_name" {
  value = var.resource_group_name
}

output "extra_subnet_ids" {
  value = { for k, s in azurerm_subnet.extra : k => s.id }
}

output "subnet_cidrs" {
  description = "CIDRs of the NVA and Bastion subnets, used for NSG rules elsewhere."
  value = {
    nva_trust = var.cidrs.nva_trust
    nva_mgmt  = var.cidrs.nva_mgmt
    bastion   = var.cidrs.bastion
  }
}
