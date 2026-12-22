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
# variable `CLOUDFLARE_API_TOKEN` scoped strictly to Zone Settings Edit + DNS Edit
# on the managed zones. Never commit Cloudflare API tokens or zone IDs to Git.
provider "cloudflare" {}

variable "managed_zones" {
  description = <<-EOT
    Optional map of shared Cloudflare root zones managed centrally, keyed by a
    public-safe slug (for example, "primary"). Supply real zone IDs only via
    private HCP workspace variables, never in public Git.
  EOT
  type = map(object({
    zone_id          = string
    enable_dnssec    = optional(bool, true)
    ssl_mode         = optional(string, "strict")
    min_tls_version  = optional(string, "1.2")
    always_use_https = optional(bool, true)
    automatic_https  = optional(bool, true)
    tls_1_3          = optional(string, "on")
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for k, v in var.managed_zones :
      can(regex("^[a-z0-9][a-z0-9-]*$", k)) &&
      can(regex("^[0-9a-f]{32}$", v.zone_id)) &&
      contains(["strict", "full"], v.ssl_mode) &&
      contains(["1.2", "1.3"], v.min_tls_version) &&
      contains(["on", "off", "zrt"], v.tls_1_3)
    ])
    error_message = "Each managed zone needs a valid slug, 32-hex lowercase zone_id, ssl_mode (strict|full), min_tls_version (1.2|1.3), and tls_1_3 (on|off|zrt)."
  }
}

variable "shared_dns_records" {
  description = <<-EOT
    Optional map of shared platform-owned DNS records (for example, apex CAA,
    SPF/DKIM/DMARC for Resend, and root verification records) keyed by a stable
    identifier. Per-app subdomain records belong in `terraform/cloudflare-apps/`.
  EOT
  type = map(object({
    zone_key = string
    name     = string
    type     = string
    content  = string
    ttl      = optional(number, 300)
    proxied  = optional(bool, false)
    priority = optional(number, null)
    comment  = optional(string, "Managed by landing-zone-azure/terraform/cloudflare-shared")
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for _, r in var.shared_dns_records :
      contains(["A", "AAAA", "CNAME", "TXT", "MX", "CAA", "NS"], upper(r.type)) &&
      r.ttl >= 1 &&
      (contains(["A", "AAAA", "CNAME"], upper(r.type)) || !r.proxied)
    ])
    error_message = "Each shared DNS record must use a supported record type, TTL >= 1, and proxied = false for non-HTTP record types."
  }

  validation {
    condition = alltrue([
      for _, r in var.shared_dns_records :
      contains(keys(var.managed_zones), r.zone_key)
    ])
    error_message = "Every shared_dns_records entry must reference a key defined in managed_zones."
  }
}

resource "cloudflare_zone_dnssec" "this" {
  for_each = { for k, v in var.managed_zones : k => v if v.enable_dnssec }

  zone_id = each.value.zone_id
  status  = "active"
}

resource "cloudflare_zone_setting" "ssl" {
  for_each = var.managed_zones

  zone_id    = each.value.zone_id
  setting_id = "ssl"
  value      = each.value.ssl_mode
}

resource "cloudflare_zone_setting" "min_tls_version" {
  for_each = var.managed_zones

  zone_id    = each.value.zone_id
  setting_id = "min_tls_version"
  value      = each.value.min_tls_version
}

resource "cloudflare_zone_setting" "always_use_https" {
  for_each = var.managed_zones

  zone_id    = each.value.zone_id
  setting_id = "always_use_https"
  value      = each.value.always_use_https ? "on" : "off"
}

resource "cloudflare_zone_setting" "automatic_https_rewrites" {
  for_each = var.managed_zones

  zone_id    = each.value.zone_id
  setting_id = "automatic_https_rewrites"
  value      = each.value.automatic_https ? "on" : "off"
}

resource "cloudflare_zone_setting" "tls_1_3" {
  for_each = var.managed_zones

  zone_id    = each.value.zone_id
  setting_id = "tls_1_3"
  value      = each.value.tls_1_3
}

resource "cloudflare_dns_record" "shared" {
  for_each = var.shared_dns_records

  zone_id  = var.managed_zones[each.value.zone_key].zone_id
  name     = each.value.name
  type     = upper(each.value.type)
  content  = each.value.content
  ttl      = each.value.ttl
  proxied  = each.value.proxied
  priority = each.value.priority
  comment  = each.value.comment
}

output "managed_zone_keys" {
  description = "Public-safe keys of Cloudflare zones managed by this workspace."
  value       = sort(keys(var.managed_zones))
}

output "shared_dns_record_keys" {
  description = "Public-safe keys of shared DNS records managed by this workspace."
  value       = sort(keys(var.shared_dns_records))
}
