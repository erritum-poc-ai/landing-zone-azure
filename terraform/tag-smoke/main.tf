terraform {
  required_version = ">= 1.12, < 2.0"

  required_providers {
    azapi = {
      source  = "Azure/azapi"
      version = "2.14.0"
    }
  }
}

# The tag cleanup has already run. Forget the completed PATCH without
# contacting Azure to execute it again. Keep the original workspace history.
removed {
  from = azapi_resource_action.smoke_tag

  lifecycle {
    destroy = false
  }
}

output "operation_retired" {
  description = "The one-time bootstrap operation has no live Azure actions."
  value       = true
}
