mock_provider "azapi" {
  override_during = plan
}

variables {
  initial_management_group_id = "lz-example"
  tenant_id                   = "00000000-0000-0000-0000-000000000001"
  subscription_id             = "00000000-0000-0000-0000-000000000002"
}

override_resource {
  override_during = plan
  target          = azapi_resource.intermediate_root
  values = {
    id = "/providers/Microsoft.Management/managementGroups/lz-root"
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.branch["lz-platform"]
  values = {
    id = "/providers/Microsoft.Management/managementGroups/lz-platform"
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.branch["lz-landing-zones"]
  values = {
    id = "/providers/Microsoft.Management/managementGroups/lz-landing-zones"
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.initial_group
  values = {
    id = "/providers/Microsoft.Management/managementGroups/lz-example"
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.workload_group["lz-prod"]
  values = {
    id = "/providers/Microsoft.Management/managementGroups/lz-prod"
  }
}

run "build_the_initial_hierarchy" {
  command = plan

  assert {
    condition = (
      azapi_resource.intermediate_root.name == "lz-root" &&
      azapi_resource.intermediate_root.body.properties.details.parent.id ==
      "/providers/Microsoft.Management/managementGroups/00000000-0000-0000-0000-000000000001"
    )
    error_message = "The intermediate root must attach directly beneath the approved tenant root."
  }

  assert {
    condition = (
      toset(keys(azapi_resource.branch)) == toset(["lz-platform", "lz-landing-zones"]) &&
      alltrue([
        for branch in azapi_resource.branch :
        branch.name != "lz-root" && branch.body.properties.details.parent.id == azapi_resource.intermediate_root.id
      ])
    )
    error_message = "Only the Platform and Landing Zones branches should attach to the intermediate root."
  }

  assert {
    condition = (
      azapi_resource.initial_group.name == "lz-example" &&
      azapi_resource.initial_group.body.properties.details.parent.id == azapi_resource.branch["lz-landing-zones"].id &&
      toset(keys(azapi_resource.workload_group)) == toset(["lz-nonprod", "lz-prod"]) &&
      alltrue([
        for wg in values(azapi_resource.workload_group) :
        wg.body.properties.details.parent.id == azapi_resource.branch["lz-landing-zones"].id
      ]) &&
      alltrue([
        for group in concat([azapi_resource.intermediate_root, azapi_resource.initial_group], values(azapi_resource.branch), values(azapi_resource.workload_group)) :
        group.parent_id == "/" && group.type == "Microsoft.Management/managementGroups@2023-04-01"
      ])
    )
    error_message = "Initial non-production, lz-nonprod, and lz-prod must be under Landing Zones, and each group must use the tenant-scoped management group API."
  }

  assert {
    condition = (
      azapi_resource.initial_subscription_placement.type == "Microsoft.Management/managementGroups/subscriptions@2023-04-01" &&
      azapi_resource.initial_subscription_placement.parent_id == azapi_resource.initial_group.id &&
      azapi_resource.initial_subscription_placement.name == var.subscription_id
    )
    error_message = "The approved initial subscription must be placed directly under the initial non-production group."
  }
}

run "sandbox_groups_are_empty_siblings" {
  command = plan

  assert {
    condition = (
      toset(keys(azapi_resource.move_sandbox)) == toset(["lz-move-a", "lz-move-b"]) &&
      alltrue([
        for key, group in azapi_resource.move_sandbox :
        group.name == key && group.type == "Microsoft.Management/managementGroups@2023-04-01" &&
        group.parent_id == "/" &&
        group.body.properties.details.parent.id == azapi_resource.branch["lz-landing-zones"].id
      ])
    )
    error_message = "Both sandbox groups must be direct children of Landing Zones."
  }

  assert {
    condition = (
      azapi_resource.initial_subscription_placement.parent_id == azapi_resource.initial_group.id &&
      length(azapi_resource.backup_subscription_placement) == 0 &&
      length(azapi_resource.prod_subscription_placement) == 0
    )
    error_message = "Sandbox setup must preserve the default subscription placements."
  }
}

run "distinguish_original_group_and_policy_labels" {
  command = plan

  assert {
    condition = (
      azapi_resource.initial_group.body.properties.displayName == "Original Workloads" &&
      alltrue([
        for key, definition in merge(azapi_resource.initial_audit_definition, azapi_resource.initial_extended_audit_definition) :
        startswith(definition.body.properties.displayName, "Original Workloads: ") &&
        merge(azapi_resource.initial_audit_assignment, azapi_resource.initial_extended_audit_assignment)[key].body.properties.displayName == definition.body.properties.displayName
      ])
    )
    error_message = "Use the original group label consistently on definitions and assignments."
  }
}

run "initial_policy_enforces_all_verified_rules" {
  command = plan

  assert {
    condition = (
      length(azapi_resource.initial_audit_definition) == 4 &&
      length(azapi_resource.initial_audit_assignment) == 4 &&
      alltrue([
        for key, definition in azapi_resource.initial_audit_definition :
        definition.parent_id == azapi_resource.initial_group.id &&
        definition.body.properties.policyRule.then.effect == "deny" &&
        azapi_resource.initial_audit_assignment[key].parent_id == azapi_resource.initial_group.id &&
        azapi_resource.initial_audit_assignment[key].body.properties.enforcementMode == "Default" &&
        azapi_resource.initial_audit_assignment[key].body.properties.policyDefinitionId == "${azapi_resource.initial_group.id}/providers/Microsoft.Authorization/policyDefinitions/${definition.name}" &&
        !can(azapi_resource.initial_audit_assignment[key].body.identity)
      ])
    )
    error_message = "All four verified baseline policies must enforce Deny/Default with group-scoped assignments and no remediation identity."
  }

  assert {
    condition = (
      toset(local.required_initial_tags) == toset(["owner", "environment", "cost-centre", "data-classification"]) &&
      local.initial_audit_policies["lz-audit-resource-tags"].mode == "Indexed" &&
      local.initial_audit_policies["lz-audit-rg-tags"].mode == "All" &&
      local.initial_audit_policies["lz-audit-location"].rule.allOf[1].notEquals == "australiaeast" &&
      toset(local.initial_audit_policies["lz-audit-location"].rule.allOf[2].not.allOf[1].in) == toset(["Microsoft.Insights/diagnosticSettings", "Microsoft.Insights/actionGroups", "Microsoft.Consumption/budgets"]) &&
      local.initial_audit_policies["lz-audit-location"].rule.allOf[3].not.allOf[0].equals == "Microsoft.Web/staticSites" &&
      local.initial_audit_policies["lz-audit-location"].rule.allOf[3].not.allOf[1].equals == "eastasia" &&
      local.initial_audit_policies["lz-audit-storage-public"].rule.allOf[1].anyOf[0].notEquals == false &&
      local.initial_audit_policies["lz-audit-storage-public"].rule.allOf[1].anyOf[1].notEquals == "Disabled"
    )
    error_message = "Baseline policy rules must preserve the approved region, narrow global exceptions, required tags, and both storage public access checks."
  }
  assert {
    condition = (
      length(azapi_resource.initial_extended_audit_definition) == 2 &&
      length(azapi_resource.initial_extended_audit_assignment) == 2 &&
      toset(local.extended_tags) == toset(["org", "repo", "managed-by"]) &&
      alltrue([
        for key, definition in azapi_resource.initial_extended_audit_definition :
        definition.parent_id == azapi_resource.initial_group.id &&
        definition.body.properties.policyRule.then.effect == "audit" &&
        azapi_resource.initial_extended_audit_assignment[key].parent_id == azapi_resource.initial_group.id &&
        length(azapi_resource.initial_extended_audit_assignment[key].name) <= 24 &&
        azapi_resource.initial_extended_audit_assignment[key].body.properties.enforcementMode == "Default" &&
        azapi_resource.initial_extended_audit_assignment[key].body.properties.policyDefinitionId == "${azapi_resource.initial_group.id}/providers/Microsoft.Authorization/policyDefinitions/${definition.name}" &&
        !can(azapi_resource.initial_extended_audit_assignment[key].body.identity)
      ])
    )
    error_message = "ADR-0006 extended tag policies must stay in Audit/Default mode scoped to the initial non-production group with no remediation identity."
  }

  assert {
    condition = (
      length(azapi_resource.landing_zones_audit_definition) == 6 &&
      length(azapi_resource.landing_zones_audit_assignment) == 6 &&
      alltrue([
        for key, definition in azapi_resource.landing_zones_audit_definition :
        definition.parent_id == azapi_resource.branch["lz-landing-zones"].id &&
        definition.body.properties.policyRule.then.effect == "deny" &&
        azapi_resource.landing_zones_audit_assignment[key].parent_id == azapi_resource.branch["lz-landing-zones"].id &&
        length(azapi_resource.landing_zones_audit_assignment[key].name) <= 24 &&
        azapi_resource.landing_zones_audit_assignment[key].body.properties.enforcementMode == "Default" &&
        azapi_resource.landing_zones_audit_assignment[key].body.properties.policyDefinitionId == "${azapi_resource.branch["lz-landing-zones"].id}/providers/Microsoft.Authorization/policyDefinitions/${definition.name}" &&
        !can(azapi_resource.landing_zones_audit_assignment[key].body.identity)
      ])
    )
    error_message = "Shared baseline policies at lz-landing-zones must enforce Deny/Default with assignment names <= 24 chars and no remediation identity."
  }
}

run "reject_invalid_tenant_id" {
  command = plan

  variables {
    tenant_id = "not-a-tenant-id"
  }

  expect_failures = [var.tenant_id]
}

run "reject_invalid_subscription_id" {
  command = plan

  variables {
    subscription_id = "not-a-subscription-id"
  }

  expect_failures = [var.subscription_id]
}

run "place_backup_subscription_under_platform" {
  command = plan

  variables {
    backup_subscription_id = "00000000-0000-0000-0000-000000000003"
  }

  assert {
    condition = (
      length(azapi_resource.backup_subscription_placement) == 1 &&
      azapi_resource.backup_subscription_placement[0].type == "Microsoft.Management/managementGroups/subscriptions@2023-04-01" &&
      azapi_resource.backup_subscription_placement[0].parent_id == azapi_resource.branch["lz-platform"].id &&
      azapi_resource.backup_subscription_placement[0].name == var.backup_subscription_id
    )
    error_message = "The backup subscription must be placed directly under lz-platform."
  }
}

run "reject_shared_backup_subscription" {
  command = plan

  variables {
    backup_subscription_id = "00000000-0000-0000-0000-000000000002"
  }

  expect_failures = [var.backup_subscription_id]
}

run "place_prod_subscription_under_lz_prod" {
  command = plan

  variables {
    prod_subscription_id = "00000000-0000-0000-0000-000000000004"
  }

  assert {
    condition = (
      length(azapi_resource.prod_subscription_placement) == 1 &&
      azapi_resource.prod_subscription_placement[0].type == "Microsoft.Management/managementGroups/subscriptions@2023-04-01" &&
      azapi_resource.prod_subscription_placement[0].parent_id == azapi_resource.workload_group["lz-prod"].id &&
      azapi_resource.prod_subscription_placement[0].name == var.prod_subscription_id
    )
    error_message = "The dedicated prod subscription must be placed directly under lz-prod."
  }
}

run "reject_shared_prod_with_initial_subscription" {
  command = plan

  variables {
    prod_subscription_id = "00000000-0000-0000-0000-000000000002"
  }

  expect_failures = [var.prod_subscription_id]
}

run "reject_shared_prod_with_backup_subscription" {
  command = plan

  variables {
    backup_subscription_id = "00000000-0000-0000-0000-000000000003"
    prod_subscription_id   = "00000000-0000-0000-0000-000000000003"
  }

  expect_failures = [var.prod_subscription_id]
}

run "no_backup_subscription_no_storage_audit" {
  command = plan

  assert {
    condition = (
      length(azapi_resource.backup_storage_audit_definition) == 0 &&
      length(azapi_resource.backup_storage_audit_assignment) == 0
    )
    error_message = "Never fall back to the provider's initial subscription when backup placement is absent."
  }
}

run "audit_storage_only_in_the_backup_subscription" {
  command = plan

  variables {
    backup_subscription_id = "00000000-0000-0000-0000-000000000003"
    prod_subscription_id   = "00000000-0000-0000-0000-000000000004"
  }

  override_resource {
    override_during = plan
    target          = azapi_resource.backup_storage_audit_definition[0]
    values = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000003/providers/Microsoft.Authorization/policyDefinitions/lz-backup-storage-audit"
    }
  }

  assert {
    condition = (
      length(azapi_resource.backup_storage_audit_definition) == 1 &&
      length(azapi_resource.backup_storage_audit_assignment) == 1 &&
      azapi_resource.backup_storage_audit_definition[0].parent_id == "/subscriptions/${var.backup_subscription_id}" &&
      azapi_resource.backup_storage_audit_assignment[0].parent_id == "/subscriptions/${var.backup_subscription_id}" &&
      azapi_resource.backup_storage_audit_assignment[0].body.properties.policyDefinitionId == azapi_resource.backup_storage_audit_definition[0].id &&
      azapi_resource.backup_storage_audit_definition[0].body.properties.mode == "Indexed" &&
      azapi_resource.backup_storage_audit_definition[0].body.properties.policyRule.then.effect == "audit" &&
      azapi_resource.backup_storage_audit_assignment[0].body.properties.enforcementMode == "Default" &&
      length(azapi_resource.backup_storage_audit_assignment[0].name) <= 24 &&
      !can(azapi_resource.backup_storage_audit_assignment[0].body.properties.notScopes) &&
      length(azapi_resource.backup_storage_audit_assignment[0].identity) == 0
    )
    error_message = "Use a single audit-only definition and assignment in the backup subscription without exclusions or identity."
  }

  assert {
    condition = alltrue([
      for definition in azapi_resource.backup_storage_audit_definition :
      jsonencode(definition.body.properties.policyRule.if) == jsonencode({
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
      })
    ])
    error_message = "Require private data access and audit permissive firewall defaults, bypasses and IP exceptions on reachable endpoints."
  }
}

run "reject_invalid_initial_management_group_id" {
  command = plan
  variables {
    initial_management_group_id = ""
  }
  expect_failures = [var.initial_management_group_id]
}

run "empty_successor_preserves_placement" {
  command = plan
  variables {
    stage_isolated_successor = true
  }
  override_resource {
    target          = azapi_resource.successor[0]
    override_during = plan
    values          = { id = "/providers/Microsoft.Management/managementGroups/lz-initial-workloads" }
  }
  assert {
    condition = (azapi_resource.initial_subscription_placement.parent_id == azapi_resource.initial_group.id &&
      length(azapi_resource.successor_assignment) == 6 &&
      alltrue([for key, rule in azapi_resource.successor_definition :
        rule.body.properties.policyRule == merge(azapi_resource.initial_audit_definition, azapi_resource.initial_extended_audit_definition)[key].body.properties.policyRule &&
        azapi_resource.successor_assignment[key].parent_id == azapi_resource.successor[0].id
    ]))
    error_message = "The sibling must have equivalent policy rules without moving subscriptions."
  }
}
