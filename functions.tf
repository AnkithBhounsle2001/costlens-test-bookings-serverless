# Three function apps on the Flex Consumption plan. Each app needs its own plan.
# Their code is uploaded after `terraform apply`, see README.md.

locals {
  # Sizes only: settings are below, so that plans and storage don't wait for API Management.
  functions = {
    api     = { memory = 2048, max_instances = 4 }
    report  = { memory = 2048, max_instances = 1 }
    loadgen = { memory = 512, max_instances = 1 }
  }

  cosmos_settings = {
    COSMOS_ENDPOINT  = azurerm_cosmosdb_account.main.endpoint
    COSMOS_DATABASE  = azurerm_cosmosdb_sql_database.main.name
    COSMOS_CONTAINER = azurerm_cosmosdb_sql_container.bookings.name
  }

  # The API and the report. The load generator is a separate resource because it needs API Management's address,
  # and API Management needs the API app's address.
  backend_settings = {
    api = merge(local.cosmos_settings, { AZURE_CLIENT_ID = azurerm_user_assigned_identity.function["api"].client_id })
    report = merge(local.cosmos_settings, {
      AZURE_CLIENT_ID       = azurerm_user_assigned_identity.function["report"].client_id
      EXPORT_WINDOW_SECONDS = "30"
      TRAFFIC_ENABLED       = tostring(var.traffic_enabled)
    })
  }

  api_url = "${azurerm_api_management.main.gateway_url}/${azurerm_api_management_api.bookings.path}"
}

resource "azurerm_service_plan" "function" {
  for_each            = local.functions
  name                = "asp-${var.product}-${each.key}"
  resource_group_name = local.resource_group_name
  location            = var.location
  os_type             = "Linux"
  sku_name            = "FC1"
  tags                = local.tags
}

resource "azurerm_function_app_flex_consumption" "app" {
  for_each            = local.backend_settings
  name                = "func-${var.product}-${each.key}-${local.suffix}"
  resource_group_name = local.resource_group_name
  location            = var.location
  service_plan_id     = azurerm_service_plan.function[each.key].id

  runtime_name           = "python"
  runtime_version        = "3.12"
  instance_memory_in_mb  = local.functions[each.key].memory
  maximum_instance_count = local.functions[each.key].max_instances
  https_only             = true

  # Code packages. Signing in to storage with a managed identity would need a role assignment, which Contributor can't make.
  storage_container_type      = "blobContainer"
  storage_container_endpoint  = "${azurerm_storage_account.functions.primary_blob_endpoint}${azurerm_storage_container.package[each.key].name}"
  storage_authentication_type = "StorageAccountConnectionString"
  storage_access_key          = azurerm_storage_account.functions.primary_access_key

  app_settings = each.value
  tags         = local.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.function[each.key].id]
  }

  site_config {
    application_insights_connection_string = azurerm_application_insights.main.connection_string
  }

  # Only the load generator may call the API, also when it skips API Management.
  dynamic "auth_settings_v2" {
    for_each = each.key == "api" ? [1] : []
    content {
      auth_enabled           = true
      require_authentication = true
      unauthenticated_action = "Return401"
      default_provider       = "azureactivedirectory"

      active_directory_v2 {
        client_id            = azuread_application.api.client_id
        tenant_auth_endpoint = "https://login.microsoftonline.com/${data.azurerm_client_config.current.tenant_id}/v2.0"
        allowed_audiences    = [azuread_application.api.client_id]
        allowed_applications = [azurerm_user_assigned_identity.function["loadgen"].client_id]
      }

      login {
        token_store_enabled = false
      }
    }
  }
}

resource "azurerm_function_app_flex_consumption" "loadgen" {
  name                = "func-${var.product}-loadgen-${local.suffix}"
  resource_group_name = local.resource_group_name
  location            = var.location
  service_plan_id     = azurerm_service_plan.function["loadgen"].id

  runtime_name           = "python"
  runtime_version        = "3.12"
  instance_memory_in_mb  = local.functions.loadgen.memory
  maximum_instance_count = local.functions.loadgen.max_instances
  https_only             = true

  storage_container_type      = "blobContainer"
  storage_container_endpoint  = "${azurerm_storage_account.functions.primary_blob_endpoint}${azurerm_storage_container.package["loadgen"].name}"
  storage_authentication_type = "StorageAccountConnectionString"
  storage_access_key          = azurerm_storage_account.functions.primary_access_key

  app_settings = {
    API_URL               = local.api_url
    API_APP_ID            = azuread_application.api.client_id
    IDENTITY_CLIENT_ID    = azurerm_user_assigned_identity.function["loadgen"].client_id
    APIM_SUBSCRIPTION_KEY = azurerm_api_management_subscription.loadgen.primary_key
    TRAFFIC_ENABLED       = tostring(var.traffic_enabled)
  }
  tags = local.tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.function["loadgen"].id]
  }

  site_config {
    application_insights_connection_string = azurerm_application_insights.main.connection_string
  }
}
