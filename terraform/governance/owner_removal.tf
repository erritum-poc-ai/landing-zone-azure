variable "remove_successor_owner" {
  type        = bool
  description = "One-time removal of the governance apply identity's direct Owner grant on the empty successor."
  nullable    = false
  default     = false
  validation {
    condition     = !var.remove_successor_owner || var.stage_isolated_successor
    error_message = "Removal requires a staged successor."
  }
}

locals {
  successor_scope            = "/providers/Microsoft.Management/managementGroups/lz-initial-workloads"
  successor_owner_id         = "${local.successor_scope}/providers/Microsoft.Authorization/roleAssignments/c94a3890-c715-4193-b2dd-ad16e040869b"
  governance_apply_principal = "2a76065f-8133-4454-9f4d-7b6a0736be8b"
}

data "azapi_resource" "successor_children" {
  count                  = var.remove_successor_owner ? 1 : 0
  type                   = local.management_group_type
  resource_id            = local.successor_scope
  query_parameters       = { "$expand" = ["children"] }
  response_export_values = ["properties.children", "properties.details.parent.id"]
}

data "azapi_resource_list" "successor_descendants" {
  count                  = var.remove_successor_owner ? 1 : 0
  type                   = "Microsoft.Management/managementGroups/descendants@2020-05-01"
  parent_id              = local.successor_scope
  response_export_values = ["value"]
}

data "azapi_resource_list" "successor_grants" {
  count                  = var.remove_successor_owner ? 1 : 0
  type                   = "Microsoft.Authorization/roleAssignments@2022-04-01"
  parent_id              = local.successor_scope
  query_parameters       = { "$filter" = ["atScope()"] }
  response_export_values = ["value"]
}

# The only DELETE is on creation of this action. Removing the Terraform
# record with the switch off must never send a second request to Azure.
resource "azapi_resource_action" "remove_successor_owner" {
  count       = var.remove_successor_owner ? 1 : 0
  type        = "Microsoft.Authorization/roleAssignments@2022-04-01"
  method      = "DELETE"
  when        = "apply"
  resource_id = local.successor_owner_id

  lifecycle {
    precondition {
      condition = try(
        length(data.azapi_resource_list.successor_descendants[0].output.value) == 0 &&
        lower(data.azapi_resource.successor_children[0].output.properties.details.parent.id) == "/providers/microsoft.management/managementgroups/lz-landing-zones", false
      )
      error_message = "Verify the empty successor and its parent before removing access."
    }
    precondition {
      condition = length([for r in data.azapi_resource_list.successor_grants[0].output.value : r.id if
        lower(r.id) == lower(local.successor_owner_id) &&
        lower(r.properties.scope) == lower(local.successor_scope) &&
        lower(r.properties.principalId) == local.governance_apply_principal &&
        r.properties.principalType == "ServicePrincipal" &&
        lower(basename(r.properties.roleDefinitionId)) == "8e3af657-a8ff-443c-a75c-2fe8c4bcb635" &&
        try(r.properties.condition, null) == null
      ]) == 1
      error_message = "The exact unconditional governance Owner assignment must exist."
    }
    precondition {
      condition = anytrue([for r in data.azapi_resource_list.successor_grants[0].output.value :
        lower(r.properties.scope) == "/providers/microsoft.management/managementgroups/lz-landing-zones" &&
        lower(r.properties.principalId) == local.governance_apply_principal &&
        lower(basename(r.properties.roleDefinitionId)) == "f6d7dc07-9f54-4327-9f0d-514c56ab34b8" &&
        try(r.properties.condition, null) == null
      ])
      error_message = "The same principal must retain unconditional Policy Author at the parent."
    }
  }
}
