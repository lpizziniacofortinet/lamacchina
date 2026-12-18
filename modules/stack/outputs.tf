output "team_hub" {
  value = {
    vnet_id          = module.hub_team.vnet_id
    pair_a_ilb       = module.hub_team.nva_ilb_ip
    pair_a_public_ip = module.hub_team.nva_public_ip
    route_server_ips = module.hub_team.route_server_ips
    dns_inbound_ip   = module.hub_team.dns_inbound_ip
  }
}

output "pu_hub" {
  value = {
    vnet_id          = module.hub_pu.vnet_id
    pair_b_ilb       = module.hub_pu.nva_ilb_ip
    pair_b_public_ip = module.hub_pu.nva_public_ip
    dns_inbound_ip   = module.hub_pu.dns_inbound_ip
    log_collector_ip = module.pu_logging.collector_ip
    log_workspace_id = module.pu_logging.workspace_id
  }
}

output "chassis_kafka_bootstrap" {
  value = "${module.data_chassis.eventhub_namespace_fqdn}:9093"
}

output "pu_kafka_bootstrap" {
  value = "${module.data_pu.eventhub_namespace_fqdn}:9093"
}

output "adx_chassis_uri" {
  value = module.data_chassis.adx_cluster_uri
}

output "adx_pu_uri" {
  value = module.data_pu.adx_cluster_uri
}

output "aks_oidc_issuer_url" {
  value = module.aks.aks_oidc_issuer_url
}

output "ipsec_psk" {
  description = "Lab only: pre-shared key for trackside / HQ test tunnels (ipsec_auth = psk)."
  value       = random_password.ipsec_psk.result
  sensitive   = true
}

output "fortigate_configs" {
  description = "Rendered FortiOS config of Pair A and Pair B, instance 1."
  value = {
    pair_a = module.hub_team.fortigate_rendered_config
    pair_b = module.hub_pu.fortigate_rendered_config
  }
  sensitive = true
}

output "fortigate_admin_passwords" {
  value = {
    pair_a = module.hub_team.fortigate_admin_password
    pair_b = module.hub_pu.fortigate_admin_password
  }
  sensitive = true
}

output "pu_log_collector_ssh_key" {
  value     = module.pu_logging.collector_ssh_private_key
  sensitive = true
}
