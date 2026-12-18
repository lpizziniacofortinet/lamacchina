variable "create_management_groups" {
  description = "Create the CAF hierarchy (needs tenant-level rights). false in lab: policies are assigned to subscriptions or resource groups instead."
  type        = bool
  default     = false
}

variable "tenant_root_management_group_id" {
  description = "Parent of mg-blueboar-root, e.g. /providers/Microsoft.Management/managementGroups/<tenant-id>."
  type        = string
  default     = null
}

variable "subscription_placement" {
  description = "Subscription GUID => management group key (platform, team, partner). Only used with create_management_groups."
  type        = map(string)
  default     = {}
}

variable "allowed_locations" {
  type    = list(string)
  default = ["westeurope", "northeurope"]
}

variable "required_tags" {
  type = list(string)
  default = [
    "CostCenter", "CostCapBucket", "Environment", "Owner", "DataClassification",
    "FIA_AuditScope", "ManagedBy", "Project", "DevelopmentTeam",
  ]
}

variable "enforce_tags_and_locations" {
  description = "Deny (true) or audit only via DoNotEnforce (false). Start with false: AKS and Private Endpoints create helper resources."
  type        = bool
  default     = false
}

# Assignment scopes: maps of static name => resource group ID, so for_each
# keys are known at plan time.

variable "baseline_scopes" {
  description = "Deny public PaaS access, allowed locations, required tags (spec 8.3 #1, #4, #6). Ignored when create_management_groups = true (assigned to mg-blueboar-root)."
  type        = map(string)
}

variable "deny_public_ip_scopes" {
  description = "Spoke scopes where Public IPs are denied (spec 8.3 #2). Never the hubs: the FortiGate ELBs, Route Server, ER GW and Bastion need public IPs."
  type        = map(string)
}

variable "deny_public_ip_not_scopes" {
  description = "Exclusions, e.g. the PU hub resource group inside sub-bb-prod-pu-isolated."
  type        = list(string)
  default     = []
}

variable "pu_peering_scopes" {
  description = "PU scopes where peering to anything but the PU hub/spoke is denied (spec 8.3 #3, Appendix B). Ignored when create_management_groups = true (assigned to mg-landingzones-partner). Never the root."
  type        = map(string)
}

variable "team_peering_scopes" {
  description = "Policy B2 scopes on the Team side (resource groups). Ignored when create_management_groups = true (assigned to mg-platform and mg-landingzones-team)."
  type        = map(string)
  default     = {}
}

variable "pu_subscription_id" {
  description = "Policy B2: peerings whose remote VNet sits in this subscription are denied on the Team side. null in a single-subscription lab (B2 then matches the PU VNet IDs only)."
  type        = string
  default     = null
}

variable "pu_allowed_peering_vnet_ids" {
  description = "The PU hub and PU spoke VNet IDs."
  type        = list(string)
}
