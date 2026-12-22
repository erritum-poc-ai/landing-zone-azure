mock_provider "cloudflare" {
  override_during = plan
}

run "empty_defaults_manage_nothing" {
  command = plan

  assert {
    condition = (
      length(cloudflare_dns_record.app) == 0 &&
      length(cloudflare_zero_trust_access_application.app) == 0
    )
    error_message = "Empty defaults must produce zero Cloudflare changes."
  }
}

run "configures_app_dns_and_access_application" {
  command = plan

  variables {
    account_id = "abcdef0123456789abcdef0123456789"
    app_dns_records = {
      example-dev-web = {
        zone_id = "0123456789abcdef0123456789abcdef"
        name    = "dev.example.invalid"
        type    = "CNAME"
        content = "origin.example.invalid"
        proxied = true
      }
    }
    access_applications = {
      example-staging = {
        name             = "Example Staging"
        domain           = "staging.example.invalid"
        session_duration = "12h"
      }
    }
  }

  assert {
    condition = (
      cloudflare_dns_record.app["example-dev-web"].type == "CNAME" &&
      cloudflare_dns_record.app["example-dev-web"].proxied == true &&
      cloudflare_zero_trust_access_application.app["example-staging"].type == "self_hosted" &&
      cloudflare_zero_trust_access_application.app["example-staging"].session_duration == "12h" &&
      cloudflare_zero_trust_access_application.app["example-staging"].app_launcher_visible == false
    )
    error_message = "App DNS and Access application defaults must match the hardened scaffold."
  }
}

run "reject_invalid_account_id" {
  command = plan

  variables {
    account_id = "invalid-account-id"
  }

  expect_failures = [var.account_id]
}

run "reject_invalid_app_dns_record" {
  command = plan

  variables {
    app_dns_records = {
      bad-txt = {
        zone_id = "0123456789abcdef0123456789abcdef"
        name    = "_verify.example.invalid"
        type    = "TXT"
        content = "verify"
        proxied = true
      }
    }
  }

  expect_failures = [var.app_dns_records]
}

run "reject_invalid_access_duration" {
  command = plan

  variables {
    access_applications = {
      bad-app = {
        name             = "Bad App"
        domain           = "bad.example.invalid"
        session_duration = "forever"
      }
    }
  }

  expect_failures = [var.access_applications]
}
