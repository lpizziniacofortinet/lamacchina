variable "suffix" {
  description = "Short domain name used in resource names, e.g. chassis or pu."
  type        = string
}

variable "unique" {
  description = "Short random string for globally unique names (storage, Key Vault, ADX, SQL)."
  type        = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "private_endpoint_subnet_id" {
  type = string
}

variable "private_dns_zone_ids" {
  description = "Zone name => ID from the private-dns module of the same isolation domain."
  type        = map(string)
}

variable "event_hubs" {
  type = object({
    sku        = string # Standard (lab) or Premium (prod)
    capacity   = number # throughput units (Standard) or EH PUs (Premium)
    hub_name   = string
    partitions = number
  })
}

variable "service_bus" {
  description = "Premium only: Standard Service Bus supports neither Private Endpoints nor disabling public access. null disables it."
  type = object({
    capacity = number # messaging units
  })
  default = null
}

variable "adx" {
  type = object({
    sku_name           = string # e.g. "Dev(No SLA)_Standard_E2a_v4" or "Standard_L8as_v3"
    capacity           = number
    zones              = list(string)
    database_name      = string
    hot_cache_period   = string # ISO 8601, P30D
    soft_delete_period = string # ISO 8601, P90D
  })
}

variable "storage" {
  type = object({
    replication_type = string # LRS (lab) or GZRS (prod)
    containers       = list(string)
    worm_container   = optional(string)
    worm_days        = optional(number, 1095)
  })
}

variable "sql" {
  description = "Azure SQL metadata store. null disables it (the PU domain has no SQL)."
  type = object({
    sku_name       = string
    zone_redundant = bool
  })
  default = null
}

variable "key_vault_purge_protection" {
  type    = bool
  default = true
}

variable "admin_object_id" {
  description = "Entra ID object ID that becomes SQL Entra admin and Key Vault Administrator."
  type        = string
}

variable "admin_login_name" {
  type    = string
  default = "bb-platform-admins"
}

variable "tags" {
  type    = map(string)
  default = {}
}
