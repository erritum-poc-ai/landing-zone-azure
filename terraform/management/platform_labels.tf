# Reject old automation explicitly instead of silently ignoring its inputs.
variable "stage_platform_labels" {
  description = "Retired one-time tag migration. Leave disabled."
  type        = bool
  default     = false
  nullable    = false
}

variable "next_owner_tag" {
  description = "Retired migration input. Use owner_tag for the approved owner."
  type        = string
  sensitive   = true
  default     = null
}
