terraform {
  required_version = ">= 1.12, < 2.0"

  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = ">= 5.0.0, < 6.0.0"
    }
  }
}

# Authentication is supplied via a sensitive HCP Terraform workspace environment
# variable `CLOUDFLARE_API_TOKEN` scoped strictly to DNS Edit and Zero Trust
# Access Apps Edit on the target zones/account. Never commit tokens, account IDs,
# zone IDs, team domains, or email allowlists to Git.
provider "cloudflare" {}

variable "account_id" {
  description = "Cloudflare account ID (32-hex lowercase). Set only in HCP Terraform."
  type        = string
  sensitive   = true
  nullable    = false
  default     = "00000000000000000000000000000000"

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.account_id))
    error_message = "account_id must be a 32-hex lowercase Cloudflare account ID."
  }
}

variable "app_dns_records" {
  description = <<-EOT
    Optional map of persistent per-app DNS records keyed by "<repo>-<env>-<label>".
    Supply real zone IDs and target hostnames only via private HCP workspace
    variables. Ephemeral per-PR preview hostnames stay outside Terraform.
  EOT
  type = map(object({
    zone_id  = string
    name     = string
    type     = string
    content  = string
    ttl      = optional(number, 300)
    proxied  = optional(bool, false)
    priority = optional(number, null)
    comment  = optional(string, "Managed by landing-zone-azure/terraform/cloudflare-apps")
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for k, r in var.app_dns_records :
      can(regex("^[a-z0-9][a-z0-9-]*$", k)) &&
      can(regex("^[0-9a-f]{32}$", r.zone_id)) &&
      contains(["A", "AAAA", "CNAME", "TXT"], upper(r.type)) &&
      r.ttl >= 1 &&
      (upper(r.type) != "TXT" || !r.proxied)
    ])
    error_message = "Each app DNS record needs a valid key, 32-hex zone_id, supported type (A|AAAA|CNAME|TXT), TTL >= 1, and proxied = false for TXT."
  }
}

variable "access_applications" {
  description = <<-EOT
    Optional map of Cloudflare Zero Trust Access self-hosted applications keyed
    by a public-safe slug. Attach email allowlist policies and service tokens
    only via private configuration; never commit real domains or emails here.
  EOT
  type = map(object({
    name             = string
    domain           = string
    session_duration = optional(string, "24h")
    app_launcher     = optional(bool, false)
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for k, app in var.access_applications :
      can(regex("^[a-z0-9][a-z0-9-]*$", k)) &&
      length(trimspace(app.name)) > 0 &&
      length(trimspace(app.domain)) > 0 &&
      can(regex("^[1-9][0-9]*[mh]$", app.session_duration))
    ])
    error_message = "Each Access application needs a valid key, non-empty name/domain, and session_duration like '12h' or '24h'."
  }
}

resource "cloudflare_dns_record" "app" {
  for_each = var.app_dns_records

  zone_id  = each.value.zone_id
  name     = each.value.name
  type     = upper(each.value.type)
  content  = each.value.content
  ttl      = each.value.ttl
  proxied  = each.value.proxied
  priority = each.value.priority
  comment  = each.value.comment
}

resource "cloudflare_zero_trust_access_application" "app" {
  for_each = var.access_applications

  account_id                = var.account_id
  name                      = each.value.name
  domain                    = each.value.domain
  type                      = "self_hosted"
  session_duration          = each.value.session_duration
  app_launcher_visible      = each.value.app_launcher
  auto_redirect_to_identity = false
}

output "app_dns_record_keys" {
  description = "Public-safe keys of per-app DNS records managed by this workspace."
  value       = sort(keys(var.app_dns_records))
}

output "access_application_keys" {
  description = "Public-safe keys of Zero Trust Access applications managed by this workspace."
  value       = sort(keys(var.access_applications))
}
