# Data services of one isolation domain (spec 7.1 for Chassis, 7.3 for PU):
# Event Hubs, optional Service Bus, ADX, ADLS Gen2, optional Azure SQL,
# Key Vault. Every service has public access disabled, local auth off and
# a Private Endpoint in the domain's PE subnet.
#
# Not yet here: customer-managed keys (incl. cross-tenant CMK for PU).

terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
    }
  }
}

data "azurerm_client_config" "current" {}

locals {
  zone = {
    servicebus = "privatelink.servicebus.windows.net"
    kusto      = "privatelink.${var.location}.kusto.windows.net"
    blob       = "privatelink.blob.core.windows.net"
    dfs        = "privatelink.dfs.core.windows.net"
    sql        = "privatelink.database.windows.net"
    vault      = "privatelink.vaultcore.azure.net"
  }

  # Lists with a length known at plan time (the zone IDs themselves are not).
  pe_zones = {
    for k, z in local.zone : k => contains(keys(var.private_dns_zone_ids), z) ? [var.private_dns_zone_ids[z]] : []
  }
}

# ---------------------------------------------------------------- Event Hubs (data plane)

resource "azurerm_eventhub_namespace" "this" {
  name                          = "evhns-bb-${var.suffix}-${var.unique}"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  sku                           = var.event_hubs.sku
  capacity                      = var.event_hubs.capacity
  public_network_access_enabled = false
  local_authentication_enabled  = false
  minimum_tls_version           = "1.2"
  tags                          = var.tags
}

resource "azurerm_eventhub" "telemetry" {
  name              = var.event_hubs.hub_name
  namespace_id      = azurerm_eventhub_namespace.this.id
  partition_count   = var.event_hubs.partitions
  message_retention = 1
}

module "pe_eventhub" {
  source               = "../private-endpoint"
  name                 = "pe-${azurerm_eventhub_namespace.this.name}"
  resource_group_name  = var.resource_group_name
  location             = var.location
  subnet_id            = var.private_endpoint_subnet_id
  target_resource_id   = azurerm_eventhub_namespace.this.id
  subresource_names    = ["namespace"]
  private_dns_zone_ids = local.pe_zones.servicebus
  tags                 = var.tags
}

# ---------------------------------------------------------------- Service Bus (control plane)

resource "azurerm_servicebus_namespace" "this" {
  count                         = var.service_bus == null ? 0 : 1
  name                          = "sbns-bb-${var.suffix}-${var.unique}"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  sku                           = "Premium"
  capacity                      = var.service_bus.capacity
  premium_messaging_partitions  = 1
  public_network_access_enabled = false
  local_auth_enabled            = false
  minimum_tls_version           = "1.2"
  tags                          = var.tags
}

resource "azurerm_servicebus_topic" "race_events" {
  count                        = var.service_bus == null ? 0 : 1
  name                         = "sbt-race-events"
  namespace_id                 = azurerm_servicebus_namespace.this[0].id
  requires_duplicate_detection = true

  duplicate_detection_history_time_window = "PT5M"
}

resource "azurerm_servicebus_subscription" "consumers" {
  for_each           = var.service_bus == null ? toset([]) : toset(["strategy-orchestrator", "alerting", "audit-logger"])
  name               = each.value
  topic_id           = azurerm_servicebus_topic.race_events[0].id
  max_delivery_count = 10
  requires_session   = true

  dead_lettering_on_message_expiration = true
}

module "pe_servicebus" {
  count                = var.service_bus == null ? 0 : 1
  source               = "../private-endpoint"
  name                 = "pe-${azurerm_servicebus_namespace.this[0].name}"
  resource_group_name  = var.resource_group_name
  location             = var.location
  subnet_id            = var.private_endpoint_subnet_id
  target_resource_id   = azurerm_servicebus_namespace.this[0].id
  subresource_names    = ["namespace"]
  private_dns_zone_ids = local.pe_zones.servicebus
  tags                 = var.tags
}

# ---------------------------------------------------------------- ADX (hot time series)

resource "azurerm_kusto_cluster" "this" {
  name                          = "adxbb${var.suffix}${var.unique}"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  zones                         = length(var.adx.zones) > 0 ? var.adx.zones : null
  public_network_access_enabled = false
  streaming_ingestion_enabled   = false
  disk_encryption_enabled       = true
  tags                          = var.tags

  sku {
    name     = var.adx.sku_name
    capacity = var.adx.capacity
  }

  identity {
    type = "SystemAssigned"
  }
}

resource "azurerm_kusto_database" "telemetry" {
  name                = var.adx.database_name
  resource_group_name = var.resource_group_name
  location            = var.location
  cluster_name        = azurerm_kusto_cluster.this.name
  hot_cache_period    = var.adx.hot_cache_period
  soft_delete_period  = var.adx.soft_delete_period
}

# Queued ingestion with a tight batching policy (spec v1.5+, 7.1).
resource "azurerm_kusto_script" "batching_policy" {
  name        = "ingestion-batching"
  database_id = azurerm_kusto_database.telemetry.id
  script_content = join("", [
    ".alter database ['${var.adx.database_name}'] policy ingestionbatching ",
    "'{\"MaximumBatchingTimeSpan\":\"00:00:10\",\"MaximumNumberOfItems\":500,\"MaximumRawDataSizeMB\":50}'",
  ])
  continue_on_errors_enabled = false
}

module "pe_adx" {
  source               = "../private-endpoint"
  name                 = "pe-${azurerm_kusto_cluster.this.name}"
  resource_group_name  = var.resource_group_name
  location             = var.location
  subnet_id            = var.private_endpoint_subnet_id
  target_resource_id   = azurerm_kusto_cluster.this.id
  subresource_names    = ["cluster"]
  private_dns_zone_ids = concat(local.pe_zones.kusto, local.pe_zones.blob)
  tags                 = var.tags
}

# ---------------------------------------------------------------- ADLS Gen2 (cold lake)

resource "azurerm_storage_account" "lake" {
  name                            = "stbb${var.suffix}${var.unique}"
  resource_group_name             = var.resource_group_name
  location                        = var.location
  account_tier                    = "Standard"
  account_kind                    = "StorageV2"
  account_replication_type        = var.storage.replication_type
  is_hns_enabled                  = true
  public_network_access_enabled   = false
  shared_access_key_enabled       = false
  allow_nested_items_to_be_public = false
  min_tls_version                 = "TLS1_2"
  default_to_oauth_authentication = true
  tags                            = var.tags

  blob_properties {
    versioning_enabled = false # not supported with HNS; WORM uses container-level policy
  }
}

# storage_account_id makes the provider use the management plane, so this
# works even though the data plane is private-only.
resource "azurerm_storage_container" "this" {
  for_each              = toset(var.storage.containers)
  name                  = each.value
  storage_account_id    = azurerm_storage_account.lake.id
  container_access_type = "private"
}

# Left unlocked on purpose: locking is irreversible, do it by hand after review.
resource "azurerm_storage_container_immutability_policy" "worm" {
  count                                 = var.storage.worm_container == null ? 0 : 1
  storage_container_resource_manager_id = azurerm_storage_container.this[var.storage.worm_container].id
  immutability_period_in_days           = var.storage.worm_days
  protected_append_writes_enabled       = true
  locked                                = false
}

module "pe_lake" {
  for_each             = toset(["dfs", "blob"])
  source               = "../private-endpoint"
  name                 = "pe-${azurerm_storage_account.lake.name}-${each.value}"
  resource_group_name  = var.resource_group_name
  location             = var.location
  subnet_id            = var.private_endpoint_subnet_id
  target_resource_id   = azurerm_storage_account.lake.id
  subresource_names    = [each.value]
  private_dns_zone_ids = local.pe_zones[each.value]
  tags                 = var.tags
}

# ---------------------------------------------------------------- Azure SQL (metadata only)

resource "azurerm_mssql_server" "this" {
  count                         = var.sql == null ? 0 : 1
  name                          = "sql-bb-${var.suffix}-${var.unique}"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  version                       = "12.0"
  minimum_tls_version           = "1.2"
  public_network_access_enabled = false
  tags                          = var.tags

  azuread_administrator {
    login_username              = var.admin_login_name
    object_id                   = var.admin_object_id
    azuread_authentication_only = true
  }
}

resource "azurerm_mssql_database" "metadata" {
  count          = var.sql == null ? 0 : 1
  name           = "sqldb-race-metadata"
  server_id      = azurerm_mssql_server.this[0].id
  sku_name       = var.sql.sku_name
  zone_redundant = var.sql.zone_redundant
  tags           = var.tags

  short_term_retention_policy {
    retention_days = 35
  }
}

module "pe_sql" {
  count                = var.sql == null ? 0 : 1
  source               = "../private-endpoint"
  name                 = "pe-${azurerm_mssql_server.this[0].name}"
  resource_group_name  = var.resource_group_name
  location             = var.location
  subnet_id            = var.private_endpoint_subnet_id
  target_resource_id   = azurerm_mssql_server.this[0].id
  subresource_names    = ["sqlServer"]
  private_dns_zone_ids = local.pe_zones.sql
  tags                 = var.tags
}

# ---------------------------------------------------------------- Key Vault

resource "azurerm_key_vault" "this" {
  name                          = "kv-bb-${var.suffix}-${var.unique}"
  resource_group_name           = var.resource_group_name
  location                      = var.location
  tenant_id                     = data.azurerm_client_config.current.tenant_id
  sku_name                      = "premium"
  enable_rbac_authorization     = true
  public_network_access_enabled = false
  purge_protection_enabled      = var.key_vault_purge_protection
  soft_delete_retention_days    = 90
  tags                          = var.tags

  network_acls {
    default_action = "Deny"
    bypass         = "AzureServices"
  }
}

resource "azurerm_role_assignment" "kv_admin" {
  scope                = azurerm_key_vault.this.id
  role_definition_name = "Key Vault Administrator"
  principal_id         = var.admin_object_id
}

module "pe_kv" {
  source               = "../private-endpoint"
  name                 = "pe-${azurerm_key_vault.this.name}"
  resource_group_name  = var.resource_group_name
  location             = var.location
  subnet_id            = var.private_endpoint_subnet_id
  target_resource_id   = azurerm_key_vault.this.id
  subresource_names    = ["vault"]
  private_dns_zone_ids = local.pe_zones.vault
  tags                 = var.tags
}
