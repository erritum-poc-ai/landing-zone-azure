# Keep these mappings until every affected workspace has migrated.
moved {
  from = azapi_resource.pilot
  to   = azapi_resource.initial_group
}

moved {
  from = azapi_resource.pilot_subscription_placement
  to   = azapi_resource.initial_subscription_placement
}

moved {
  from = azapi_resource.pilot_audit_definition
  to   = azapi_resource.initial_audit_definition
}

moved {
  from = azapi_resource.pilot_audit_assignment
  to   = azapi_resource.initial_audit_assignment
}

moved {
  from = azapi_resource.pilot_extended_audit_definition
  to   = azapi_resource.initial_extended_audit_definition
}

moved {
  from = azapi_resource.pilot_extended_audit_assignment
  to   = azapi_resource.initial_extended_audit_assignment
}
