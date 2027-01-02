# Reject old automation explicitly instead of silently ignoring its inputs.
variable "stage_platform_labels" {
  description = "Retired one-time tag migration. Leave disabled."
  type        = bool
  default     = false
  nullable    = false
  validation {
    condition     = !var.stage_platform_labels
    error_message = "The platform label migration has retired. Review any new tag change separately."
  }
}

variable "next_owner_tag" {
  description = "Retired migration input. Use owner_tag for the approved owner."
  type        = string
  sensitive   = true
  default     = null
  validation {
    condition     = var.next_owner_tag == null
    error_message = "Remove the retired next_owner_tag input."
  }
}
