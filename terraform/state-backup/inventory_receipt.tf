# The site GET omits app settings. The release operator can read the separate
# settings endpoint, while routine Terraform must not have that permission.
variable "verified_inventory_hashes" {
  type        = map(string)
  description = "Private SHA-256 hashes of the four UTF-8 inventory values checked by the operator against the stopped Function. Omit before handoff."
  sensitive   = true
  default     = null
}

# This receipt is separate so the original four hashes remain mandatory
# and existing handoffs with an unchanged export filter still work.
variable "verified_export_prefix_sha256" {
  type        = string
  description = "Private digest of the exact EXPORT_APP_NAME_PREFIX string read back by the operator. Omit until the filter changes on the retained site."
  sensitive   = true
  default     = null
}

locals {
  inventory_slots = {
    EXPECTED_WORKSPACES = 6
    HCP_PROJECT         = 10
    PLATFORM_WORKSPACES = 12
    WORKSPACE_BINDINGS  = 13
  }
  desired_inventory_hashes = tomap({
    for name in keys(local.inventory_slots) : name => sha256(local.job_app_settings[name])
  })
}
