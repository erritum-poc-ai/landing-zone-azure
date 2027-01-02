variable "stage_isolated_successor" {
  description = "Stage an empty sibling and equivalent policies. Never move subscriptions here automatically."
  type        = bool
  default     = false
  nullable    = false
  validation {
    condition     = !var.stage_isolated_successor || lower(var.initial_management_group_id) != "lz-initial-workloads"
    error_message = "The current and successor groups must be distinct."
  }
}

resource "azapi_resource" "successor" {
  count     = var.stage_isolated_successor ? 1 : 0
  type      = local.management_group_type
  name      = "lz-initial-workloads"
  parent_id = "/"
  body = { properties = {
    displayName = "Initial Workloads"
    details     = { parent = { id = azapi_resource.branch["lz-landing-zones"].id } }
  } }
  lifecycle {
    prevent_destroy = true
  }
}

locals {
  successor_policies = { for key, policy in merge(local.initial_audit_policies, local.initial_extended_audit_policies) : key => merge(policy, {
    display_name = replace(policy.display_name, local.initial_group_display_name, "Initial Workloads")
  }) if var.stage_isolated_successor }
}
resource "azapi_resource" "successor_definition" {
  for_each = local.successor_policies

  type      = "Microsoft.Authorization/policyDefinitions@2023-04-01"
  name      = each.key
  parent_id = azapi_resource.successor[0].id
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

resource "azapi_resource" "successor_assignment" {
  for_each = local.successor_policies

  type      = "Microsoft.Authorization/policyAssignments@2023-04-01"
  name      = try(each.value.assignment_name, each.key)
  parent_id = azapi_resource.successor[0].id
  body = {
    properties = {
      displayName        = each.value.display_name
      policyDefinitionId = "${azapi_resource.successor[0].id}/providers/Microsoft.Authorization/policyDefinitions/${azapi_resource.successor_definition[each.key].name}"
      enforcementMode    = each.value.enforcement_mode
    }
  }
}
