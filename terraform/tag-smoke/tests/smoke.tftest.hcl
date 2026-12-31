mock_provider "azapi" {}

run "retired_bootstrap_requires_no_credentials" {
  command = plan

  assert {
    condition     = output.operation_retired
    error_message = "The bootstrap tag operation must remain retired."
  }
}
