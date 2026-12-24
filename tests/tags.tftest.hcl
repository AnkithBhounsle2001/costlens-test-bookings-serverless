# Checks the mandatory tags and the sign-in on the API. Azure is mocked, so no subscription is needed.
mock_provider "azurerm" {
  override_during = plan

  mock_data "azurerm_client_config" {
    defaults = {
      tenant_id = "11111111-1111-1111-1111-111111111111"
    }
  }

  mock_resource "azurerm_cosmosdb_account" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.DocumentDB/databaseAccounts/cosmos"
    }
  }

  mock_resource "azurerm_api_management" {
    defaults = {
      id          = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.ApiManagement/service/apim"
      gateway_url = "https://apim.example"
    }
  }

  mock_resource "azurerm_storage_account" {
    defaults = {
      id                    = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Storage/storageAccounts/st"
      primary_blob_endpoint = "https://st.example/"
    }
  }

  mock_data "azurerm_resource_group" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg"
    }
  }

  mock_resource "azurerm_resource_group" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg"
    }
  }

  mock_resource "azurerm_log_analytics_workspace" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.OperationalInsights/workspaces/log"
    }
  }

  mock_resource "azurerm_service_plan" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.Web/serverFarms/asp"
    }
  }

  mock_resource "azurerm_user_assigned_identity" {
    defaults = {
      id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id"
      client_id    = "33333333-3333-3333-3333-333333333333"
      principal_id = "44444444-4444-4444-4444-444444444444"
    }
  }
  mock_resource "azurerm_function_app_flex_consumption" {
    defaults = {
      default_hostname = "func.example"
    }
  }
}

mock_provider "azuread" {
  override_during = plan

  mock_resource "azuread_application" {
    defaults = {
      client_id = "22222222-2222-2222-2222-222222222222"
    }
  }
}

variables {
  subscription_id = "00000000-0000-0000-0000-000000000000"
  budget_email    = "someone@example.com"
}

run "all_mandatory_tags_are_set" {
  command = plan

  assert {
    condition = toset(keys(output.tags)) == toset([
      "env", "owner", "product", "cost-center", "backup", "managed-by", "auto-stop", "expiration-date"
    ])
    error_message = "The set of mandatory tags changed."
  }

  assert {
    condition     = alltrue([for value in values(output.tags) : length(value) > 0])
    error_message = "A mandatory tag is empty."
  }

  assert {
    condition = alltrue([for tags in [
      azurerm_resource_group.main[0].tags,
      azurerm_storage_account.functions.tags,
      azurerm_log_analytics_workspace.main.tags,
      azurerm_application_insights.main.tags,
      azurerm_cosmosdb_account.main.tags,
      azurerm_api_management.main.tags,
      azurerm_user_assigned_identity.function["api"].tags,
      azurerm_user_assigned_identity.function["report"].tags,
      azurerm_user_assigned_identity.function["loadgen"].tags,
      azurerm_function_app_flex_consumption.loadgen.tags,
      azurerm_function_app_flex_consumption.app["api"].tags,
      azurerm_function_app_flex_consumption.app["report"].tags,
      azurerm_service_plan.function["api"].tags,
      azurerm_service_plan.function["report"].tags,
      azurerm_service_plan.function["loadgen"].tags,
    ] : tomap(tags) == tomap(output.tags)])
    error_message = "A resource is missing the mandatory tags."
  }
}

run "the_api_needs_a_token_from_the_load_generator" {
  command = plan

  assert {
    condition     = azurerm_api_management_api.bookings.subscription_required
    error_message = "The API can be called without a subscription key, so the rate limit doesn't apply."
  }

  assert {
    condition = alltrue([
      strcontains(azurerm_api_management_api_policy.bookings.xml_content, "<validate-azure-ad-token"),
      strcontains(azurerm_api_management_api_policy.bookings.xml_content, "<application-id>${azurerm_user_assigned_identity.function["loadgen"].client_id}</application-id>"),
      strcontains(azurerm_api_management_api_policy.bookings.xml_content, "<rate-limit "),
    ])
    error_message = "API Management doesn't check the token and the call rate."
  }

  assert {
    condition     = azurerm_function_app_flex_consumption.app["api"].auth_settings_v2[0].require_authentication && azurerm_function_app_flex_consumption.app["api"].auth_settings_v2[0].unauthenticated_action == "Return401"
    error_message = "The API app can be called without a token."
  }

  assert {
    condition     = tolist(azurerm_function_app_flex_consumption.app["api"].auth_settings_v2[0].active_directory_v2[0].allowed_applications) == tolist([azurerm_user_assigned_identity.function["loadgen"].client_id])
    error_message = "The API app accepts tokens from apps other than the load generator."
  }

  assert {
    condition     = !azurerm_cosmosdb_account.main.local_authentication_enabled
    error_message = "Cosmos DB accepts account keys."
  }
}

run "traffic_can_be_stopped" {
  command = plan

  variables {
    traffic_enabled = false
  }

  assert {
    condition = alltrue([
      azurerm_function_app_flex_consumption.loadgen.app_settings["TRAFFIC_ENABLED"] == "false",
      azurerm_function_app_flex_consumption.app["report"].app_settings["TRAFFIC_ENABLED"] == "false",
    ])
    error_message = "The load generator or the report still runs."
  }
}

run "existing_resource_group_can_be_used" {
  command = plan

  variables {
    create_resource_group = false
  }

  assert {
    condition     = length(azurerm_resource_group.main) == 0
    error_message = "A resource group is still created."
  }
}

run "unknown_env_is_refused" {
  command = plan

  variables {
    env = "test"
  }

  expect_failures = [var.env]
}

run "bad_subscription_is_refused" {
  command = plan

  variables {
    subscription_id = "my-subscription"
  }

  expect_failures = [var.subscription_id]
}

run "bad_expiration_date_is_refused" {
  command = plan

  variables {
    expiration_date = "2027-02-30"
  }

  expect_failures = [var.expiration_date]
}
