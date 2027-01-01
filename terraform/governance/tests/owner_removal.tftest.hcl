mock_provider "azapi" {
  override_during = plan
}

variables {
  initial_management_group_id = "lz-example"
  tenant_id                   = "00000000-0000-0000-0000-000000000001"
  subscription_id             = "00000000-0000-0000-0000-000000000002"
}


run "no_removal_by_default" {
  command = plan
  assert {
    condition     = length(azapi_resource_action.remove_successor_owner) == 0
    error_message = "The default must leave all assignments alone."
  }
}
run "reject_without_successor" {
  command = plan
  variables { remove_successor_owner = true }
  expect_failures = [var.remove_successor_owner]
}

run "exact" {
  command = plan
  variables {
    stage_isolated_successor = true
    remove_successor_owner   = true
  }
  override_data {
    target = data.azapi_resource.successor_children
    values = { output = { properties = { children = [], details = { parent = { id = "/providers/Microsoft.Management/managementGroups/lz-landing-zones" } } } } }
  }
  override_data {
    target = data.azapi_resource_list.successor_descendants
    values = { output = { value = [] } }
  }
  override_data {
    target = data.azapi_resource_list.successor_grants
    values = { output = { value = [
      { id = "/providers/Microsoft.Management/managementGroups/lz-initial-workloads/providers/Microsoft.Authorization/roleAssignments/c94a3890-c715-4193-b2dd-ad16e040869b", properties = { scope = "/providers/Microsoft.Management/managementGroups/lz-initial-workloads", principalId = "2a76065f-8133-4454-9f4d-7b6a0736be8b", principalType = "ServicePrincipal", roleDefinitionId = "8e3af657-a8ff-443c-a75c-2fe8c4bcb635" } },
      { id = "parent", properties = { scope = "/providers/Microsoft.Management/managementGroups/lz-landing-zones", principalId = "2a76065f-8133-4454-9f4d-7b6a0736be8b", principalType = "ServicePrincipal", roleDefinitionId = "f6d7dc07-9f54-4327-9f0d-514c56ab34b8", condition = null } }
    ] } }
  }
  assert {
    condition     = one(azapi_resource_action.remove_successor_owner).resource_id == "/providers/Microsoft.Management/managementGroups/lz-initial-workloads/providers/Microsoft.Authorization/roleAssignments/c94a3890-c715-4193-b2dd-ad16e040869b" && one(azapi_resource_action.remove_successor_owner).method == "DELETE" && one(azapi_resource_action.remove_successor_owner).when == "apply"
    error_message = "Only the exact assignment can be removed."
  }
}

run "wrong_principal" {
  command = plan
  variables {
    stage_isolated_successor = true
    remove_successor_owner   = true
  }
  override_data {
    target = data.azapi_resource.successor_children
    values = { output = { properties = { children = [], details = { parent = { id = "/providers/Microsoft.Management/managementGroups/lz-landing-zones" } } } } }
  }
  override_data {
    target = data.azapi_resource_list.successor_descendants
    values = { output = { value = [] } }
  }
  override_data {
    target = data.azapi_resource_list.successor_grants
    values = { output = { value = [
      { id = "/providers/Microsoft.Management/managementGroups/lz-initial-workloads/providers/Microsoft.Authorization/roleAssignments/c94a3890-c715-4193-b2dd-ad16e040869b", properties = { scope = "/providers/Microsoft.Management/managementGroups/lz-initial-workloads", principalId = "different", principalType = "ServicePrincipal", roleDefinitionId = "8e3af657-a8ff-443c-a75c-2fe8c4bcb635" } },
      { id = "parent", properties = { scope = "/providers/Microsoft.Management/managementGroups/lz-landing-zones", principalId = "2a76065f-8133-4454-9f4d-7b6a0736be8b", principalType = "ServicePrincipal", roleDefinitionId = "f6d7dc07-9f54-4327-9f0d-514c56ab34b8", condition = null } }
    ] } }
  }
  expect_failures = [azapi_resource_action.remove_successor_owner]
}

run "populated" {
  command = plan
  variables {
    stage_isolated_successor = true
    remove_successor_owner   = true
  }
  override_data {
    target = data.azapi_resource.successor_children
    values = { output = { properties = { children = [{}], details = { parent = { id = "/providers/Microsoft.Management/managementGroups/lz-landing-zones" } } } } }
  }
  override_data {
    target = data.azapi_resource_list.successor_descendants
    values = { output = { value = [{}] } }
  }
  override_data {
    target = data.azapi_resource_list.successor_grants
    values = { output = { value = [
      { id = "/providers/Microsoft.Management/managementGroups/lz-initial-workloads/providers/Microsoft.Authorization/roleAssignments/c94a3890-c715-4193-b2dd-ad16e040869b", properties = { scope = "/providers/Microsoft.Management/managementGroups/lz-initial-workloads", principalId = "2a76065f-8133-4454-9f4d-7b6a0736be8b", principalType = "ServicePrincipal", roleDefinitionId = "8e3af657-a8ff-443c-a75c-2fe8c4bcb635" } },
      { id = "parent", properties = { scope = "/providers/Microsoft.Management/managementGroups/lz-landing-zones", principalId = "2a76065f-8133-4454-9f4d-7b6a0736be8b", principalType = "ServicePrincipal", roleDefinitionId = "f6d7dc07-9f54-4327-9f0d-514c56ab34b8", condition = null } }
    ] } }
  }
  expect_failures = [azapi_resource_action.remove_successor_owner]
}

run "conditional_parent" {
  command = plan
  variables {
    stage_isolated_successor = true
    remove_successor_owner   = true
  }
  override_data {
    target = data.azapi_resource.successor_children
    values = { output = { properties = { children = [], details = { parent = { id = "/providers/Microsoft.Management/managementGroups/lz-landing-zones" } } } } }
  }
  override_data {
    target = data.azapi_resource_list.successor_descendants
    values = { output = { value = [] } }
  }
  override_data {
    target = data.azapi_resource_list.successor_grants
    values = { output = { value = [
      { id = "/providers/Microsoft.Management/managementGroups/lz-initial-workloads/providers/Microsoft.Authorization/roleAssignments/c94a3890-c715-4193-b2dd-ad16e040869b", properties = { scope = "/providers/Microsoft.Management/managementGroups/lz-initial-workloads", principalId = "2a76065f-8133-4454-9f4d-7b6a0736be8b", principalType = "ServicePrincipal", roleDefinitionId = "8e3af657-a8ff-443c-a75c-2fe8c4bcb635" } },
      { id = "parent", properties = { scope = "/providers/Microsoft.Management/managementGroups/lz-landing-zones", principalId = "2a76065f-8133-4454-9f4d-7b6a0736be8b", principalType = "ServicePrincipal", roleDefinitionId = "f6d7dc07-9f54-4327-9f0d-514c56ab34b8", condition = "restricted" } }
    ] } }
  }
  expect_failures = [azapi_resource_action.remove_successor_owner]
}

run "different_assignment" {
  command = plan
  variables {
    stage_isolated_successor = true
    remove_successor_owner   = true
  }
  override_data {
    target = data.azapi_resource.successor_children
    values = { output = { properties = { children = [], details = { parent = { id = "/providers/Microsoft.Management/managementGroups/lz-landing-zones" } } } } }
  }
  override_data {
    target = data.azapi_resource_list.successor_descendants
    values = { output = { value = [] } }
  }
  override_data {
    target = data.azapi_resource_list.successor_grants
    values = { output = { value = [
      { id = "different", properties = { scope = "/providers/Microsoft.Management/managementGroups/lz-initial-workloads", principalId = "2a76065f-8133-4454-9f4d-7b6a0736be8b", principalType = "ServicePrincipal", roleDefinitionId = "8e3af657-a8ff-443c-a75c-2fe8c4bcb635" } },
      { id = "parent", properties = { scope = "/providers/Microsoft.Management/managementGroups/lz-landing-zones", principalId = "2a76065f-8133-4454-9f4d-7b6a0736be8b", principalType = "ServicePrincipal", roleDefinitionId = "f6d7dc07-9f54-4327-9f0d-514c56ab34b8", condition = null } }
    ] } }
  }
  expect_failures = [azapi_resource_action.remove_successor_owner]
}
