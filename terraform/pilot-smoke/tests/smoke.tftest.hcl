mock_provider "azapi" {}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000001"
  tag_operation   = "Merge"
}

override_data {
  target = data.azapi_resource.pilot
  values = {
    output = { location = "australiaeast", tags = { environment = "test" } }
  }
}

run "merge_only_the_smoke_tag" {
  command = plan

  assert {
    condition = azapi_resource_action.smoke_tag.method == "PATCH" && (
      azapi_resource_action.smoke_tag.body.operation == "Merge" &&
      length(azapi_resource_action.smoke_tag.body.properties.tags) == 1 &&
      azapi_resource_action.smoke_tag.body.properties.tags["lz-pilot-smoke-test"] == "hcp-terraform"
    )
    error_message = "Merge must touch only the reserved tag."
  }
}

run "delete_only_the_smoke_tag" {
  command = plan

  variables {
    tag_operation = "Delete"
  }

  assert {
    condition = azapi_resource_action.smoke_tag.method == "PATCH" && (
      azapi_resource_action.smoke_tag.body.operation == "Delete" &&
      length(azapi_resource_action.smoke_tag.body.properties.tags) == 1 &&
      azapi_resource_action.smoke_tag.body.properties.tags["lz-pilot-smoke-test"] == "hcp-terraform"
    )
    error_message = "Cleanup must touch only the reserved key and value."
  }
}

run "target_only_the_pilot_tags_endpoint" {
  command = plan

  assert {
    condition = azapi_resource_action.smoke_tag.when == "apply" && (
      azapi_resource_action.smoke_tag.resource_id ==
      "/subscriptions/00000000-0000-0000-0000-000000000001/resourceGroups/rg-azure-pilot-bootstrap/providers/Microsoft.Resources/tags/default"
    )
    error_message = "Only the pilot group's tag endpoint should be targeted, and only during apply."
  }
}

run "refuse_an_invalid_subscription_id" {
  command = plan

  variables {
    subscription_id = "not-a-subscription-id"
  }

  expect_failures = [var.subscription_id]
}

run "use_an_allowed_azure_tag_prefix" {
  command = plan

  assert {
    condition = alltrue(flatten([
      for key in keys(azapi_resource_action.smoke_tag.body.properties.tags) : [
        for prefix in ["microsoft", "azure", "windows"] : !startswith(lower(key), prefix)
      ]
    ]))
    error_message = "The Azure Tags API rejects tag names starting with microsoft, azure, or windows."
  }
}

run "refuse_other_regions" {
  command = plan

  override_data {
    target = data.azapi_resource.pilot
    values = {
      output = { location = "australiasoutheast", tags = {} }
    }
  }

  expect_failures = [azapi_resource_action.smoke_tag]
}

run "refuse_a_conflicting_tag" {
  command = plan

  override_data {
    target = data.azapi_resource.pilot
    values = {
      output = { location = "australiaeast", tags = { Lz-Pilot-Smoke-Test = "someone-else" } }
    }
  }

  expect_failures = [azapi_resource_action.smoke_tag]
}

run "refuse_replacing_all_tags" {
  command = plan

  variables {
    tag_operation = "Replace"
  }

  expect_failures = [var.tag_operation]
}
