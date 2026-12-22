mock_provider "azapi" {
  override_during = plan
}

variables {
  tenant_id       = "00000000-0000-0000-0000-000000000001"
  subscription_id = "00000000-0000-0000-0000-000000000002"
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
  target          = azapi_resource.branch["lz-landing-zones"]
  values = {
    id = "/providers/Microsoft.Management/managementGroups/lz-landing-zones"
  }
}

override_resource {
  override_during = plan
  target          = azapi_resource.pilot
  values = {
    id = "/providers/Microsoft.Management/managementGroups/lz-pilot"
  }
}

run "build_the_pilot_hierarchy" {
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
      azapi_resource.pilot.name == "lz-pilot" &&
      azapi_resource.pilot.body.properties.details.parent.id == azapi_resource.branch["lz-landing-zones"].id &&
      alltrue([
        for group in concat([azapi_resource.intermediate_root, azapi_resource.pilot], values(azapi_resource.branch)) :
        group.parent_id == "/" && group.type == "Microsoft.Management/managementGroups@2023-04-01"
      ])
    )
    error_message = "Pilot must be under Landing Zones, and each group must use the tenant-scoped management group API."
  }

  assert {
    condition = (
      azapi_resource.pilot_subscription_placement.type == "Microsoft.Management/managementGroups/subscriptions@2023-04-01" &&
      azapi_resource.pilot_subscription_placement.parent_id == azapi_resource.pilot.id &&
      azapi_resource.pilot_subscription_placement.name == var.subscription_id
    )
    error_message = "The approved pilot subscription must be placed directly under lz-pilot."
  }
}

run "pilot_policy_enforces_only_verified_rules" {
  command = plan

  assert {
    condition = (
      length(azapi_resource.pilot_audit_definition) == 4 &&
      length(azapi_resource.pilot_audit_assignment) == 4 &&
      alltrue([
        for key, definition in azapi_resource.pilot_audit_definition :
        definition.parent_id == azapi_resource.pilot.id &&
        azapi_resource.pilot_audit_assignment[key].parent_id == azapi_resource.pilot.id &&
        azapi_resource.pilot_audit_assignment[key].body.properties.policyDefinitionId == "${azapi_resource.pilot.id}/providers/Microsoft.Authorization/policyDefinitions/${definition.name}" &&
        !can(azapi_resource.pilot_audit_assignment[key].body.identity)
      ])
    )
    error_message = "Every pilot policy must remain paired with a Pilot-scoped assignment without a remediation identity."
  }

  assert {
    condition = (
      alltrue([
        for key in ["lz-audit-location", "lz-audit-resource-tags", "lz-audit-rg-tags"] :
        azapi_resource.pilot_audit_definition[key].body.properties.policyRule.then.effect == "deny" &&
        azapi_resource.pilot_audit_assignment[key].body.properties.enforcementMode == "Default"
      ]) &&
      azapi_resource.pilot_audit_definition["lz-audit-storage-public"].body.properties.policyRule.then.effect == "audit" &&
      azapi_resource.pilot_audit_assignment["lz-audit-storage-public"].body.properties.enforcementMode == "DoNotEnforce"
    )
    error_message = "Only the three verified pilot policies may enforce Deny/Default; storage privacy must remain Audit/DoNotEnforce until exercised."
  }

  assert {
    condition = (
      toset(local.required_pilot_tags) == toset(["owner", "environment", "cost-centre", "data-classification"]) &&
      local.pilot_audit_policies["lz-audit-resource-tags"].mode == "Indexed" &&
      local.pilot_audit_policies["lz-audit-rg-tags"].mode == "All" &&
      local.pilot_audit_policies["lz-audit-location"].rule.allOf[1].notEquals == "australiaeast" &&
      toset(local.pilot_audit_policies["lz-audit-location"].rule.allOf[2].not.allOf[1].in) == toset(["Microsoft.Insights/diagnosticSettings", "Microsoft.Consumption/budgets"]) &&
      local.pilot_audit_policies["lz-audit-storage-public"].rule.allOf[1].anyOf[0].notEquals == false &&
      local.pilot_audit_policies["lz-audit-storage-public"].rule.allOf[1].anyOf[1].notEquals == "Disabled"
    )
    error_message = "Pilot policy rules must preserve the approved region, narrow global exceptions, required tags, and both storage public access checks."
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
