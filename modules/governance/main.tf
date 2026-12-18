# Management groups and the "non-negotiable" Azure Policy guardrails (spec 8.3).
#
# Implemented (spec v1.6 numbering): #1 deny public PaaS access,
# #2 deny Public IPs in spokes, #3 Policy B1 (PU may only peer inside the
# PU domain), #4 Policy B2 (Team may not peer into PU), #5 allowed
# locations, #7 required FinOps tags.
# Not yet here: #6 CMK + TLS on Storage/SQL/KV, #8 signed images (Ratify).

terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
    }
  }
}

# ---------------------------------------------------------------- Management groups

resource "azurerm_management_group" "root" {
  count                      = var.create_management_groups ? 1 : 0
  name                       = "mg-blueboar-root"
  display_name               = "mg-blueboar-root"
  parent_management_group_id = var.tenant_root_management_group_id
}

resource "azurerm_management_group" "child" {
  for_each = var.create_management_groups ? {
    platform = "mg-platform"
    team     = "mg-landingzones-team"
    partner  = "mg-landingzones-partner"
  } : {}
  name                       = each.value
  display_name               = each.value
  parent_management_group_id = azurerm_management_group.root[0].id
}

resource "azurerm_management_group_subscription_association" "this" {
  for_each            = var.create_management_groups ? var.subscription_placement : {}
  management_group_id = azurerm_management_group.child[each.value].id
  subscription_id     = "/subscriptions/${each.key}"
}

# ---------------------------------------------------------------- Custom definitions

locals {
  definition_mg_id = var.create_management_groups ? azurerm_management_group.root[0].id : null

  public_access_types = {
    "Microsoft.Storage/storageAccounts"            = "Microsoft.Storage/storageAccounts/publicNetworkAccess"
    "Microsoft.KeyVault/vaults"                    = "Microsoft.KeyVault/vaults/publicNetworkAccess"
    "Microsoft.EventHub/namespaces"                = "Microsoft.EventHub/namespaces/publicNetworkAccess"
    "Microsoft.ServiceBus/namespaces"              = "Microsoft.ServiceBus/namespaces/publicNetworkAccess"
    "Microsoft.Kusto/clusters"                     = "Microsoft.Kusto/clusters/publicNetworkAccess"
    "Microsoft.Sql/servers"                        = "Microsoft.Sql/servers/publicNetworkAccess"
    "Microsoft.ContainerRegistry/registries"       = "Microsoft.ContainerRegistry/registries/publicNetworkAccess"
    "Microsoft.Batch/batchAccounts"                = "Microsoft.Batch/batchAccounts/publicNetworkAccess"
    "Microsoft.MachineLearningServices/workspaces" = "Microsoft.MachineLearningServices/workspaces/publicNetworkAccess"
  }
}

resource "azurerm_policy_definition" "deny_public_paas" {
  name                = "bb-deny-public-paas"
  display_name        = "BB: deny public network access on PaaS"
  policy_type         = "Custom"
  mode                = "Indexed"
  management_group_id = local.definition_mg_id

  policy_rule = jsonencode({
    if = {
      anyOf = [
        for type, alias in local.public_access_types : {
          allOf = [
            { field = "type", equals = type },
            { field = alias, notEquals = "Disabled" },
          ]
        }
      ]
    }
    then = { effect = "Deny" }
  })
}

resource "azurerm_policy_definition" "deny_public_ip" {
  name                = "bb-deny-public-ip"
  display_name        = "BB: deny Public IP addresses in spokes"
  policy_type         = "Custom"
  mode                = "All"
  management_group_id = local.definition_mg_id

  policy_rule = jsonencode({
    if   = { field = "type", equals = "Microsoft.Network/publicIPAddresses" }
    then = { effect = "Deny" }
  })
}

resource "azurerm_policy_definition" "deny_pu_peering" {
  name                = "bb-deny-pu-cross-peering"
  display_name        = "BB: PU VNets may only peer inside the PU domain"
  policy_type         = "Custom"
  mode                = "All"
  management_group_id = local.definition_mg_id

  parameters = jsonencode({
    allowedRemoteVnets = { type = "Array" }
  })

  policy_rule = jsonencode({
    if = {
      allOf = [
        { field = "type", equals = "Microsoft.Network/virtualNetworks/virtualNetworkPeerings" },
        {
          field = "Microsoft.Network/virtualNetworks/virtualNetworkPeerings/remoteVirtualNetwork.id"
          notIn = "[parameters('allowedRemoteVnets')]"
        },
      ]
    }
    then = { effect = "Deny" }
  })
}

# Policy B2 (spec v1.6 Appendix B): the Team side may not peer into the PU domain.
resource "azurerm_policy_definition" "deny_peering_into_pu" {
  name                = "bb-deny-peering-into-pu"
  display_name        = "BB: Team VNets may not peer into the PU domain"
  policy_type         = "Custom"
  mode                = "All"
  management_group_id = local.definition_mg_id

  parameters = jsonencode({
    puVnetIds             = { type = "Array" }
    puSubscriptionPattern = { type = "String" }
  })

  policy_rule = jsonencode({
    if = {
      allOf = [
        { field = "type", equals = "Microsoft.Network/virtualNetworks/virtualNetworkPeerings" },
        {
          anyOf = [
            {
              field = "Microsoft.Network/virtualNetworks/virtualNetworkPeerings/remoteVirtualNetwork.id"
              in    = "[parameters('puVnetIds')]"
            },
            {
              field = "Microsoft.Network/virtualNetworks/virtualNetworkPeerings/remoteVirtualNetwork.id"
              like  = "[parameters('puSubscriptionPattern')]"
            },
          ]
        },
      ]
    }
    then = { effect = "Deny" }
  })
}

# ---------------------------------------------------------------- Assignments

locals {
  builtin_allowed_locations = "/providers/Microsoft.Authorization/policyDefinitions/e56962a6-4747-49cd-b67b-bf8b01975c4c"
  builtin_require_tag       = "/providers/Microsoft.Authorization/policyDefinitions/871b6d14-10aa-478d-b590-94f262ecfa99"

  # With management groups, assign at mg-blueboar-root / mg-landingzones-partner
  # (spec 8.3); otherwise at the resource groups given by the caller.
  # Map keys are static so for_each works before the scopes exist.
  baseline_scopes = var.create_management_groups ? {
    root = { id = azurerm_management_group.root[0].id, kind = "mg" }
  } : { for k, id in var.baseline_scopes : k => { id = id, kind = "rg" } }

  pu_peering_scopes = var.create_management_groups ? {
    partner = { id = azurerm_management_group.child["partner"].id, kind = "mg" }
  } : { for k, id in var.pu_peering_scopes : k => { id = id, kind = "rg" } }

  deny_public_ip_scopes = { for k, id in var.deny_public_ip_scopes : k => { id = id, kind = "rg" } }

  team_peering_scopes = var.create_management_groups ? {
    platform = { id = azurerm_management_group.child["platform"].id, kind = "mg" }
    team     = { id = azurerm_management_group.child["team"].id, kind = "mg" }
  } : { for k, id in var.team_peering_scopes : k => { id = id, kind = "rg" } }

  # Never matches when no PU subscription is given (single-subscription lab).
  pu_subscription_pattern = var.pu_subscription_id == null ? "/subscriptions/none/*" : "/subscriptions/${var.pu_subscription_id}/*"

  raw_assignments = concat(
    [for k, s in local.baseline_scopes : {
      key        = "deny-public-paas"
      scope_key  = k
      scope      = s
      definition = azurerm_policy_definition.deny_public_paas.id
      parameters = null
      not_scopes = []
      enforce    = true
    }],
    [for k, s in local.baseline_scopes : {
      key        = "allowed-locations"
      scope_key  = k
      scope      = s
      definition = local.builtin_allowed_locations
      parameters = jsonencode({ listOfAllowedLocations = { value = var.allowed_locations } })
      not_scopes = []
      enforce    = var.enforce_tags_and_locations
    }],
    flatten([for k, s in local.baseline_scopes : [for t in var.required_tags : {
      key        = "tag-${lower(replace(t, "_", "-"))}"
      scope_key  = k
      scope      = s
      definition = local.builtin_require_tag
      parameters = jsonencode({ tagName = { value = t } })
      not_scopes = []
      enforce    = var.enforce_tags_and_locations
    }]]),
    [for k, s in local.deny_public_ip_scopes : {
      key        = "deny-public-ip"
      scope_key  = k
      scope      = s
      definition = azurerm_policy_definition.deny_public_ip.id
      parameters = null
      not_scopes = var.deny_public_ip_not_scopes
      enforce    = true
    }],
    [for k, s in local.pu_peering_scopes : {
      key        = "deny-pu-peering"
      scope_key  = k
      scope      = s
      definition = azurerm_policy_definition.deny_pu_peering.id
      parameters = jsonencode({ allowedRemoteVnets = { value = var.pu_allowed_peering_vnet_ids } })
      not_scopes = []
      enforce    = true
    }],
    [for k, s in local.team_peering_scopes : {
      key        = "deny-peer-into-pu"
      scope_key  = k
      scope      = s
      definition = azurerm_policy_definition.deny_peering_into_pu.id
      parameters = jsonencode({
        puVnetIds             = { value = var.pu_allowed_peering_vnet_ids }
        puSubscriptionPattern = { value = local.pu_subscription_pattern }
      })
      not_scopes = []
      enforce    = true
    }],
  )

  assignments = {
    for a in local.raw_assignments : "${a.key}|${a.scope_key}" => {
      # Assignment names: max 24 characters at management-group scope.
      name       = substr("bb-${a.key}", 0, 24)
      kind       = a.scope.kind
      scope_id   = a.scope.id
      definition = a.definition
      parameters = a.parameters
      not_scopes = a.not_scopes
      enforce    = a.enforce
    }
  }
}

resource "azurerm_management_group_policy_assignment" "this" {
  for_each             = { for k, a in local.assignments : k => a if a.kind == "mg" }
  name                 = each.value.name
  management_group_id  = each.value.scope_id
  policy_definition_id = each.value.definition
  parameters           = each.value.parameters
  not_scopes           = each.value.not_scopes
  enforce              = each.value.enforce
}

resource "azurerm_resource_group_policy_assignment" "this" {
  for_each             = { for k, a in local.assignments : k => a if a.kind == "rg" }
  name                 = each.value.name
  resource_group_id    = each.value.scope_id
  policy_definition_id = each.value.definition
  parameters           = each.value.parameters
  not_scopes           = each.value.not_scopes
  enforce              = each.value.enforce
}

output "management_group_ids" {
  value = var.create_management_groups ? merge(
    { root = azurerm_management_group.root[0].id },
    { for k, mg in azurerm_management_group.child : k => mg.id },
  ) : {}
}
