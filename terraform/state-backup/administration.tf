# Extend the existing sensitive inventory without replacing its hidden values.
variable "administration_bindings" {
  description = "Owner-verified IDs and lineages. Explicitly set github-admin lineage to null only before its first state."
  type        = map(object({ id = string, lineage = string }))
  sensitive   = true
  nullable    = false
  default     = {}
  validation {
    condition = length(var.administration_bindings) == 0 || (
      toset(keys(var.administration_bindings)) == toset(["cloudflare-credentials", "github-admin"]) &&
      !contains(var.hcp_projects, "platform-administration") &&
      !anytrue([for key in keys(var.workspace_bindings) : startswith(key, "platform-administration/")]) &&
      length(var.workspace_bindings) <= 98 &&
      length(distinct([for b in values(var.administration_bindings) : try(b.id, "")])) == 2 &&
      alltrue([for name, b in var.administration_bindings : try(
        can(regex("^ws-[a-zA-Z0-9]+$", b.id)) &&
        !contains([for old in values(var.workspace_bindings) : old.id], b.id) &&
      (b.lineage == null ? name == "github-admin" : trimspace(b.lineage) != ""), false)])
    )
    error_message = "Supply both administration workspaces with unique IDs and approved lineages. Only uninitialised github-admin may have a null lineage."
  }
}

locals {
  admin_enabled = length(var.administration_bindings) != 0
  admin_inventory = local.admin_enabled ? {
    platform-administration = sort(keys(var.administration_bindings))
  } : {}
  backup_projects  = concat(var.hcp_projects, local.admin_enabled ? ["platform-administration"] : [])
  backup_inventory = merge(var.expected_workspaces, local.admin_inventory)
  backup_platform  = merge(var.platform_workspaces, local.admin_inventory)
  backup_bindings = merge(var.workspace_bindings, {
    for name, binding in var.administration_bindings : "platform-administration/${name}" => binding
  })
  pending_github = try(var.administration_bindings["github-admin"].lineage == null, false)
  pending_filter = local.pending_github ? " or (Project == \"platform-administration\" and Workspace == \"github-admin\" and Status == \"awaiting-first-state\")" : ""
}
