# Who may call the API, and what each function app may do in the database.

# The API's identity in Microsoft Entra ID. Callers ask for tokens with this app as the audience.
resource "azuread_application" "api" {
  display_name     = var.product
  sign_in_audience = "AzureADMyOrg"

  api {
    requested_access_token_version = 2
  }
}

resource "azuread_service_principal" "api" {
  client_id = azuread_application.api.client_id
}

# One identity per function app. User-assigned, because API Management and the API check the load generator's client ID,
# and the database roles can be set before the apps exist.
resource "azurerm_user_assigned_identity" "function" {
  for_each            = local.functions
  name                = "id-${var.product}-${each.key}"
  resource_group_name = local.resource_group_name
  location            = var.location
  tags                = local.tags
}

locals {
  # Cosmos DB built-in data roles.
  cosmos_roles = {
    api    = "00000000-0000-0000-0000-000000000002" # Data Contributor: read and write
    report = "00000000-0000-0000-0000-000000000001" # Data Reader: read only
  }
}

resource "azurerm_cosmosdb_sql_role_assignment" "function" {
  for_each            = local.cosmos_roles
  resource_group_name = local.resource_group_name
  account_name        = azurerm_cosmosdb_account.main.name
  role_definition_id  = "${azurerm_cosmosdb_account.main.id}/sqlRoleDefinitions/${each.value}"
  principal_id        = azurerm_user_assigned_identity.function[each.key].principal_id
  scope               = azurerm_cosmosdb_account.main.id
}
