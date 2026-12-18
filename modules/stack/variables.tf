variable "environment" {
  description = "lab or prod."
  type        = string
}

variable "location" {
  type    = string
  default = "westeurope"
}

variable "owner" {
  type    = string
  default = "platform-eng@blueboar.racing"
}

variable "admin_object_id" {
  description = "Entra ID group/user object ID: SQL Entra admin and Key Vault Administrator. Defaults to the identity running Terraform."
  type        = string
  default     = null
}

# ---------------------------------------------------------------- Governance

variable "governance" {
  type = object({
    create_management_groups        = bool
    tenant_root_management_group_id = optional(string)
    subscription_placement          = optional(map(string), {})
    enforce_tags_and_locations      = bool
  })
}

# ---------------------------------------------------------------- Hubs

variable "team_hub" {
  type = object({
    enable_route_server         = bool
    enable_expressroute_gateway = bool
    enable_bastion              = bool
    bastion_sku                 = string
    dns_forwarding_rules        = optional(map(list(string)), {})
  })
}

variable "pu_hub" {
  type = object({
    enable_bastion       = bool
    bastion_sku          = string
    dns_forwarding_rules = optional(map(list(string)), {})
  })
}

variable "fortigate_team" {
  description = "Pair A."
  type = object({
    instance_count           = number
    vm_size                  = string
    dedicated_sync_mgmt_nics = bool
    accelerated_networking   = bool
    accept_marketplace_terms = bool
    lab_allow_spoke_egress   = bool
  })
}

variable "fortigate_pu" {
  description = "Pair B."
  type = object({
    instance_count           = number
    vm_size                  = string
    dedicated_sync_mgmt_nics = bool
    accelerated_networking   = bool
    accept_marketplace_terms = bool
    lab_allow_spoke_egress   = bool
  })
}

# ---------------------------------------------------------------- Data

variable "chassis_data" {
  type = object({
    event_hubs_sku      = string
    event_hubs_capacity = number
    service_bus_units   = optional(number) # null = no Service Bus (needs Premium)
    adx_sku             = string
    adx_capacity        = number
    adx_zones           = list(string)
    storage_replication = string
    sql_sku             = optional(string) # null = no SQL
    sql_zone_redundant  = bool
    kv_purge_protection = bool
  })
}

variable "pu_data" {
  type = object({
    event_hubs_sku      = string
    event_hubs_capacity = number
    adx_sku             = string
    adx_capacity        = number
    adx_zones           = list(string)
    storage_replication = string
    kv_purge_protection = bool
  })
}

# ---------------------------------------------------------------- Compute

variable "aks" {
  type = object({
    kubernetes_version = optional(string)
    sku_tier           = string
    zones              = list(string)
    system_vm_size     = string
    system_node_count  = number
    stream_vm_size     = string
    stream_max_count   = number
    apps_vm_size       = string
    apps_min_count     = number
    apps_max_count     = number
  })
}

variable "enable_batch" {
  type    = bool
  default = false
}

variable "enable_avd" {
  type    = bool
  default = true
}

# ---------------------------------------------------------------- Management

variable "management" {
  type = object({
    enable_sentinel   = bool
    retention_in_days = number
    daily_quota_gb    = number
  })
}

variable "pu_log_reader_principal_ids" {
  description = "Principals (e.g. the Team SOC group) granted Log Analytics Reader on law-bb-pu-weu for Sentinel cross-workspace queries."
  type        = list(string)
  default     = []
}
