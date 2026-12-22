locals {
  required_pilot_tags = ["owner", "environment", "cost-centre", "data-classification"]

  pilot_audit_policies = {
    "lz-audit-location" = {
      display_name     = "Pilot: deny resources outside Australia East"
      mode             = "All"
      effect           = "deny"
      enforcement_mode = "Default"
      rule = {
        allOf = [
          { field = "location", exists = "true" },
          { field = "location", notEquals = "australiaeast" },
          {
            not = {
              allOf = [
                { field = "location", equals = "global" },
                { field = "type", in = ["Microsoft.Insights/diagnosticSettings", "Microsoft.Consumption/budgets"] },
              ]
            }
          },
        ]
      }
    }
    "lz-audit-resource-tags" = {
      display_name     = "Pilot: deny missing or empty resource tags"
      mode             = "Indexed"
      effect           = "deny"
      enforcement_mode = "Default"
      rule = {
        allOf = [
          { field = "type", notEquals = "Microsoft.Resources/subscriptions/resourceGroups" },
          { anyOf = local.missing_pilot_tags },
        ]
      }
    }
    "lz-audit-rg-tags" = {
      display_name     = "Pilot: deny missing or empty resource group tags"
      mode             = "All"
      effect           = "deny"
      enforcement_mode = "Default"
      rule = {
        allOf = [
          { field = "type", equals = "Microsoft.Resources/subscriptions/resourceGroups" },
          { anyOf = local.missing_pilot_tags },
        ]
      }
    }
    "lz-audit-storage-public" = {
      display_name     = "Pilot: audit storage accounts without explicit private settings"
      mode             = "Indexed"
      effect           = "audit"
      enforcement_mode = "DoNotEnforce"
      rule = {
        allOf = [
          { field = "type", equals = "Microsoft.Storage/storageAccounts" },
          {
            anyOf = [
              { field = "Microsoft.Storage/storageAccounts/allowBlobPublicAccess", notEquals = false },
              { field = "Microsoft.Storage/storageAccounts/publicNetworkAccess", notEquals = "Disabled" },
            ]
          },
        ]
      }
    }
  }

  missing_pilot_tags = [for tag in local.required_pilot_tags : {
    anyOf = [
      { field = "tags['${tag}']", exists = "false" },
      { field = "tags['${tag}']", equals = "" },
    ]
  }]
}

resource "azapi_resource" "pilot_audit_definition" {
  for_each = local.pilot_audit_policies

  type      = "Microsoft.Authorization/policyDefinitions@2023-04-01"
  name      = each.key
  parent_id = azapi_resource.pilot.id
  body = {
    properties = {
      displayName = each.value.display_name
      policyType  = "Custom"
      mode        = each.value.mode
      policyRule = {
        if   = each.value.rule
        then = { effect = each.value.effect }
      }
    }
  }
}

resource "azapi_resource" "pilot_audit_assignment" {
  for_each = local.pilot_audit_policies

  type      = "Microsoft.Authorization/policyAssignments@2023-04-01"
  name      = each.key
  parent_id = azapi_resource.pilot.id
  body = {
    properties = {
      displayName        = each.value.display_name
      policyDefinitionId = "${azapi_resource.pilot.id}/providers/Microsoft.Authorization/policyDefinitions/${azapi_resource.pilot_audit_definition[each.key].name}"
      enforcementMode    = each.value.enforcement_mode
    }
  }
}
