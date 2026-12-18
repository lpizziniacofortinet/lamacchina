output "ilb_frontend_ip" {
  description = "Next hop for spoke route tables."
  value       = var.ilb_frontend_ip
}

output "public_ip" {
  description = "IPsec endpoint (External LB frontend) for trackside and remote sites."
  value       = azurerm_public_ip.elb.ip_address
}

output "trust_ips" {
  description = "port2 IPs, used as BGP peers by Azure Route Server."
  value       = var.private_ips.trust
}

output "admin_username" {
  value = var.admin_username
}

output "admin_password" {
  value     = random_password.admin.result
  sensitive = true
}

output "rendered_config" {
  description = "FortiOS config pushed to instance 1 (sensitive: may contain the lab PSK)."
  value       = local.fortios_config["0"]
  sensitive   = true
}

output "vm_ids" {
  value = [for vm in azurerm_linux_virtual_machine.fgt : vm.id]
}
