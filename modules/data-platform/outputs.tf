output "eventhub_namespace_id" {
  value = azurerm_eventhub_namespace.this.id
}

output "eventhub_namespace_fqdn" {
  description = "Kafka bootstrap server is <fqdn>:9093."
  value       = "${azurerm_eventhub_namespace.this.name}.servicebus.windows.net"
}

output "servicebus_namespace_id" {
  value = try(azurerm_servicebus_namespace.this[0].id, null)
}

output "adx_cluster_id" {
  value = azurerm_kusto_cluster.this.id
}

output "adx_cluster_uri" {
  value = azurerm_kusto_cluster.this.uri
}

output "storage_account_id" {
  value = azurerm_storage_account.lake.id
}

output "key_vault_id" {
  value = azurerm_key_vault.this.id
}

output "sql_server_id" {
  value = try(azurerm_mssql_server.this[0].id, null)
}
