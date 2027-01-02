locals {
  required_initial_tags = ["owner", "environment", "cost-centre", "data-classification"]
  # ADR-0006 extended tags rolled out in Audit mode before promoting to Deny.
  extended_tags = ["org", "repo", "managed-by"]

  initial_audit_policies = {
    "lz-audit-location" = {
      display_name     = "${local.initial_group_display_name}: deny locations outside Australia East except approved global and East Asia resources"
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
                { field = "type", in = ["Microsoft.Insights/diagnosticSettings", "Microsoft.Insights/actionGroups", "Microsoft.Consumption/budgets"] },
              ]
            }
          },
          {
            not = {
              allOf = [
                { field = "type", equals = "Microsoft.Web/staticSites" },
                { field = "location", equals = "eastasia" },
              ]
            }
          },
        ]
      }
    }
    "lz-audit-resource-tags" = {
      display_name     = "${local.initial_group_display_name}: deny missing or empty resource tags"
      mode             = "Indexed"
      effect           = "deny"
      enforcement_mode = "Default"
      rule = {
        allOf = [
          { field = "type", notEquals = "Microsoft.Resources/subscriptions/resourceGroups" },
          { anyOf = local.missing_initial_tags },
        ]
      }
    }
    "lz-audit-rg-tags" = {
      display_name     = "${local.initial_group_display_name}: deny missing or empty resource group tags"
      mode             = "All"
      effect           = "deny"
      enforcement_mode = "Default"
      rule = {
        allOf = [
          { field = "type", equals = "Microsoft.Resources/subscriptions/resourceGroups" },
          { anyOf = local.missing_initial_tags },
        ]
      }
    }
    "lz-audit-storage-public" = {
      display_name     = "${local.initial_group_display_name}: deny storage accounts without explicit private settings"
      mode             = "Indexed"
      effect           = "deny"
      enforcement_mode = "Default"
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

  missing_initial_tags = [for tag in local.required_initial_tags : {
    anyOf = [
      { field = "tags['${tag}']", exists = "false" },
      { field = "tags['${tag}']", equals = "" },
    ]
  }]

  missing_extended_tags = [for tag in local.extended_tags : {
    anyOf = [
      { field = "tags['${tag}']", exists = "false" },
      { field = "tags['${tag}']", equals = "" },
    ]
  }]

  # ADR-0006 audit-first rollout for org, repo, and managed-by tags. Keep in
  # audit mode until existing resources are tagged and compliance is verified.
  initial_extended_audit_policies = {
    "lz-audit-extended-resource-tags" = {
      display_name     = "${local.initial_group_display_name}: audit missing or empty extended resource tags"
      assignment_name  = "lz-audit-ext-res-tags"
      mode             = "Indexed"
      effect           = "audit"
      enforcement_mode = "Default"
      rule = {
        allOf = [
          { field = "type", notEquals = "Microsoft.Resources/subscriptions/resourceGroups" },
          { anyOf = local.missing_extended_tags },
        ]
      }
    }
    "lz-audit-extended-rg-tags" = {
      display_name     = "${local.initial_group_display_name}: audit missing or empty extended resource group tags"
      assignment_name  = "lz-audit-ext-rg-tags"
      mode             = "All"
      effect           = "audit"
      enforcement_mode = "Default"
      rule = {
        allOf = [
          { field = "type", equals = "Microsoft.Resources/subscriptions/resourceGroups" },
          { anyOf = local.missing_extended_tags },
        ]
      }
    }
  }
}

resource "azapi_resource" "initial_audit_definition" {
  for_each = local.initial_audit_policies

  type      = "Microsoft.Authorization/policyDefinitions@2023-04-01"
  name      = each.key
  parent_id = azapi_resource.initial_group.id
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

resource "azapi_resource" "initial_audit_assignment" {
  for_each = local.initial_audit_policies

  type      = "Microsoft.Authorization/policyAssignments@2023-04-01"
  name      = each.key
  parent_id = azapi_resource.initial_group.id
  body = {
    properties = {
      displayName        = each.value.display_name
      policyDefinitionId = "${azapi_resource.initial_group.id}/providers/Microsoft.Authorization/policyDefinitions/${azapi_resource.initial_audit_definition[each.key].name}"
      enforcementMode    = each.value.enforcement_mode
    }
  }
}

resource "azapi_resource" "initial_extended_audit_definition" {
  for_each = local.initial_extended_audit_policies

  type      = "Microsoft.Authorization/policyDefinitions@2023-04-01"
  name      = each.key
  parent_id = azapi_resource.initial_group.id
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

resource "azapi_resource" "initial_extended_audit_assignment" {
  for_each = local.initial_extended_audit_policies

  type      = "Microsoft.Authorization/policyAssignments@2023-04-01"
  name      = each.value.assignment_name
  parent_id = azapi_resource.initial_group.id
  body = {
    properties = {
      displayName        = each.value.display_name
      policyDefinitionId = "${azapi_resource.initial_group.id}/providers/Microsoft.Authorization/policyDefinitions/${azapi_resource.initial_extended_audit_definition[each.key].name}"
      enforcementMode    = each.value.enforcement_mode
    }
  }
}

# Shared baseline policies at lz-landing-zones promoted in-place from Audit to
# Deny (keeping resource keys and ARM assignment names unchanged to preserve
# compliance history and avoid recreates). Every assignment name is <= 24 chars.
locals {
  landing_zones_audit_policies = {
    "lz-land-location" = {
      display_name    = "Landing zones: deny resources outside Australia East"
      assignment_name = "lz-land-location"
      mode            = local.initial_audit_policies["lz-audit-location"].mode
      rule            = local.initial_audit_policies["lz-audit-location"].rule
    }
    "lz-land-resource-tags" = {
      display_name    = "Landing zones: deny missing or empty resource tags"
      assignment_name = "lz-land-res-tags"
      mode            = local.initial_audit_policies["lz-audit-resource-tags"].mode
      rule            = local.initial_audit_policies["lz-audit-resource-tags"].rule
    }
    "lz-land-rg-tags" = {
      display_name    = "Landing zones: deny missing or empty resource group tags"
      assignment_name = "lz-land-rg-tags"
      mode            = local.initial_audit_policies["lz-audit-rg-tags"].mode
      rule            = local.initial_audit_policies["lz-audit-rg-tags"].rule
    }
    "lz-land-storage-public" = {
      display_name    = "Landing zones: deny storage accounts without explicit private settings"
      assignment_name = "lz-land-storage-pub"
      mode            = local.initial_audit_policies["lz-audit-storage-public"].mode
      rule            = local.initial_audit_policies["lz-audit-storage-public"].rule
    }
    "lz-land-ext-resource-tags" = {
      display_name    = "Landing zones: deny missing or empty extended resource tags"
      assignment_name = "lz-land-ext-res-tags"
      mode            = local.initial_extended_audit_policies["lz-audit-extended-resource-tags"].mode
      rule            = local.initial_extended_audit_policies["lz-audit-extended-resource-tags"].rule
    }
    "lz-land-ext-rg-tags" = {
      display_name    = "Landing zones: deny missing or empty extended resource group tags"
      assignment_name = "lz-land-ext-rg-tags"
      mode            = local.initial_extended_audit_policies["lz-audit-extended-rg-tags"].mode
      rule            = local.initial_extended_audit_policies["lz-audit-extended-rg-tags"].rule
    }
  }
}

resource "azapi_resource" "landing_zones_audit_definition" {
  for_each = local.landing_zones_audit_policies

  type      = "Microsoft.Authorization/policyDefinitions@2023-04-01"
  name      = each.key
  parent_id = azapi_resource.branch["lz-landing-zones"].id
  body = {
    properties = {
      displayName = each.value.display_name
      policyType  = "Custom"
      mode        = each.value.mode
      policyRule = {
        if   = each.value.rule
        then = { effect = "deny" }
      }
    }
  }
}

resource "azapi_resource" "landing_zones_audit_assignment" {
  for_each = local.landing_zones_audit_policies

  type      = "Microsoft.Authorization/policyAssignments@2023-04-01"
  name      = each.value.assignment_name
  parent_id = azapi_resource.branch["lz-landing-zones"].id
  body = {
    properties = {
      displayName        = each.value.display_name
      policyDefinitionId = "${azapi_resource.branch["lz-landing-zones"].id}/providers/Microsoft.Authorization/policyDefinitions/${azapi_resource.landing_zones_audit_definition[each.key].name}"
      enforcementMode    = "Default"
    }
  }
}

# The backup subscription is outside lz-landing-zones. Its job uses Storage
# service endpoints, so selected networks are an intentional operating mode.
resource "azapi_resource" "backup_storage_audit_definition" {
  count     = length(azapi_resource.backup_subscription_placement)
  type      = "Microsoft.Authorization/policyDefinitions@2023-04-01"
  name      = "lz-backup-storage-audit"
  parent_id = "/subscriptions/${azapi_resource.backup_subscription_placement[count.index].name}"
  body = {
    properties = {
      displayName = "Backup: audit storage account access settings"
      policyType  = "Custom"
      mode        = "Indexed"
      policyRule = {
        if = {
          allOf = [
            { field = "type", equals = "Microsoft.Storage/storageAccounts" },
            {
              anyOf = [
                { field = "Microsoft.Storage/storageAccounts/allowBlobPublicAccess", notEquals = false },
                { field = "Microsoft.Storage/storageAccounts/allowSharedKeyAccess", notEquals = false },
                {
                  allOf = [
                    { field = "Microsoft.Storage/storageAccounts/publicNetworkAccess", notEquals = "Disabled" },
                    {
                      anyOf = [
                        { field = "Microsoft.Storage/storageAccounts/networkAcls.defaultAction", notEquals = "Deny" },
                        { field = "Microsoft.Storage/storageAccounts/networkAcls.bypass", notEquals = "None" },
                        { count = { field = "Microsoft.Storage/storageAccounts/networkAcls.ipRules[*]" }, greater = 0 },
                      ]
                    },
                  ]
                },
              ]
            },
          ]
        }
        then = { effect = "audit" }
      }
    }
  }
}

resource "azapi_resource" "backup_storage_audit_assignment" {
  count     = length(azapi_resource.backup_storage_audit_definition)
  type      = "Microsoft.Authorization/policyAssignments@2023-04-01"
  name      = "lz-backup-storage-audit"
  parent_id = azapi_resource.backup_storage_audit_definition[count.index].parent_id
  body = {
    properties = {
      displayName        = "Backup: audit storage account access settings"
      policyDefinitionId = azapi_resource.backup_storage_audit_definition[count.index].id
      enforcementMode    = "Default"
    }
  }
}
