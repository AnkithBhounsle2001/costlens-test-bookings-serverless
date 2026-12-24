# The API's public address. It accepts only tokens from the load generator and limits the call rate.

resource "azurerm_api_management" "main" {
  name                = "apim-${var.product}-${local.suffix}"
  resource_group_name = local.resource_group_name
  location            = var.location
  publisher_name      = var.publisher_name
  publisher_email     = var.budget_email
  sku_name            = "Consumption_0"
  tags                = local.tags
}

resource "azurerm_api_management_api" "bookings" {
  name                  = "bookings"
  resource_group_name   = local.resource_group_name
  api_management_name   = azurerm_api_management.main.name
  revision              = "1"
  display_name          = "Bookings API"
  path                  = "v1"
  protocols             = ["https"]
  service_url           = "https://${azurerm_function_app_flex_consumption.app["api"].default_hostname}/api"
  subscription_required = true
}

locals {
  operations = {
    create = { method = "POST", url = "/bookings" }
    list   = { method = "GET", url = "/bookings" }
    read   = { method = "GET", url = "/bookings/{booking_id}" }
  }
}

resource "azurerm_api_management_api_operation" "route" {
  for_each            = local.operations
  operation_id        = each.key
  api_name            = azurerm_api_management_api.bookings.name
  api_management_name = azurerm_api_management.main.name
  resource_group_name = local.resource_group_name
  display_name        = each.key
  method              = each.value.method
  url_template        = each.value.url

  dynamic "template_parameter" {
    for_each = strcontains(each.value.url, "{booking_id}") ? [1] : []
    content {
      name     = "booking_id"
      type     = "string"
      required = true
    }
  }
}

resource "azurerm_api_management_api_policy" "bookings" {
  api_name            = azurerm_api_management_api.bookings.name
  api_management_name = azurerm_api_management.main.name
  resource_group_name = local.resource_group_name

  xml_content = <<-XML
    <policies>
      <inbound>
        <base />
        <validate-azure-ad-token tenant-id="${data.azurerm_client_config.current.tenant_id}">
          <client-application-ids>
            <application-id>${azurerm_user_assigned_identity.function["loadgen"].client_id}</application-id>
          </client-application-ids>
          <audiences>
            <audience>${azuread_application.api.client_id}</audience>
          </audiences>
        </validate-azure-ad-token>
        <rate-limit calls="600" renewal-period="60" />
      </inbound>
      <backend>
        <base />
      </backend>
      <outbound>
        <base />
      </outbound>
      <on-error>
        <base />
      </on-error>
    </policies>
  XML
}

# The Consumption tier limits the call rate only for calls with a subscription key.
resource "azurerm_api_management_subscription" "loadgen" {
  display_name        = "Load generator"
  api_management_name = azurerm_api_management.main.name
  resource_group_name = local.resource_group_name
  api_id              = "${azurerm_api_management.main.id}/apis/${azurerm_api_management_api.bookings.name}"
  state               = "active"
  allow_tracing       = false
}
