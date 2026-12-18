# sub-bb-management (spec 8.4): Log Analytics + Microsoft Sentinel.
# Not yet here: FortiAnalyzer, data connectors, analytics rules (FW-98 P1),
# Managed Grafana/Prometheus, and the PU-side log path (see README).

terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
    }
  }
}

variable "unique" {
  type = string
}

variable "resource_group_name" {
  type = string
}

variable "location" {
  type = string
}

variable "retention_in_days" {
  type    = number
  default = 90
}

variable "enable_sentinel" {
  type    = bool
  default = true
}

variable "daily_quota_gb" {
  description = "Cap ingestion (lab cost guard). -1 = unlimited."
  type        = number
  default     = -1
}

variable "tags" {
  type    = map(string)
  default = {}
}

resource "azurerm_log_analytics_workspace" "this" {
  name                = "log-bb-${var.unique}"
  resource_group_name = var.resource_group_name
  location            = var.location
  sku                 = "PerGB2018"
  retention_in_days   = var.retention_in_days
  daily_quota_gb      = var.daily_quota_gb
  tags                = var.tags
}

resource "azurerm_sentinel_log_analytics_workspace_onboarding" "this" {
  count        = var.enable_sentinel ? 1 : 0
  workspace_id = azurerm_log_analytics_workspace.this.id
}

output "workspace_id" {
  value = azurerm_log_analytics_workspace.this.id
}
