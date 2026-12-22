mock_provider "cloudflare" {
  override_during = plan
}

run "empty_defaults_manage_nothing" {
  command = plan

  assert {
    condition = (
      length(cloudflare_zone_dnssec.this) == 0 &&
      length(cloudflare_zone_setting.ssl) == 0 &&
      length(cloudflare_dns_record.shared) == 0
    )
    error_message = "Empty defaults must produce zero Cloudflare changes."
  }
}

run "configures_zone_baseline_and_shared_dns" {
  command = plan

  variables {
    managed_zones = {
      primary = {
        zone_id = "0123456789abcdef0123456789abcdef"
      }
    }
    shared_dns_records = {
      apex-dmarc = {
        zone_key = "primary"
        name     = "_dmarc.example.invalid"
        type     = "TXT"
        content  = "v=DMARC1; p=reject;"
      }
    }
  }

  assert {
    condition = (
      cloudflare_zone_dnssec.this["primary"].status == "active" &&
      cloudflare_zone_setting.ssl["primary"].value == "strict" &&
      cloudflare_zone_setting.min_tls_version["primary"].value == "1.2" &&
      cloudflare_zone_setting.always_use_https["primary"].value == "on" &&
      cloudflare_zone_setting.automatic_https_rewrites["primary"].value == "on" &&
      cloudflare_zone_setting.tls_1_3["primary"].value == "on" &&
      cloudflare_dns_record.shared["apex-dmarc"].proxied == false &&
      cloudflare_dns_record.shared["apex-dmarc"].type == "TXT"
    )
    error_message = "Managed zone must apply hardened TLS/DNSSEC defaults and unproxied shared TXT records."
  }
}

run "reject_invalid_zone_id" {
  command = plan

  variables {
    managed_zones = {
      primary = {
        zone_id = "not-a-valid-zone-id"
      }
    }
  }

  expect_failures = [var.managed_zones]
}

run "reject_proxied_txt_record" {
  command = plan

  variables {
    managed_zones = {
      primary = {
        zone_id = "0123456789abcdef0123456789abcdef"
      }
    }
    shared_dns_records = {
      bad-txt = {
        zone_key = "primary"
        name     = "@"
        type     = "TXT"
        content  = "v=spf1 -all"
        proxied  = true
      }
    }
  }

  expect_failures = [var.shared_dns_records]
}

run "reject_unknown_zone_key" {
  command = plan

  variables {
    managed_zones = {
      primary = {
        zone_id = "0123456789abcdef0123456789abcdef"
      }
    }
    shared_dns_records = {
      orphan = {
        zone_key = "missing"
        name     = "@"
        type     = "CAA"
        content  = "0 issue \"letsencrypt.org\""
      }
    }
  }

  expect_failures = [var.shared_dns_records]
}
