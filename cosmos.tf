# Bookings database. Apps sign in with their managed identities; account keys are turned off.

resource "azurerm_cosmosdb_account" "main" {
  name                         = "cosmos-${var.product}-${local.suffix}"
  resource_group_name          = local.resource_group_name
  location                     = var.location
  offer_type                   = "Standard"
  kind                         = "GlobalDocumentDB"
  free_tier_enabled            = false
  local_authentication_enabled = false
  minimal_tls_version          = "Tls12"
  tags                         = local.tags

  consistency_policy {
    consistency_level = "Session"
  }

  geo_location {
    location          = var.location
    failover_priority = 0
  }
}

resource "azurerm_cosmosdb_sql_database" "main" {
  name                = "bookings"
  resource_group_name = local.resource_group_name
  account_name        = azurerm_cosmosdb_account.main.name
}

resource "azurerm_cosmosdb_sql_container" "bookings" {
  name                  = "bookings"
  resource_group_name   = local.resource_group_name
  account_name          = azurerm_cosmosdb_account.main.name
  database_name         = azurerm_cosmosdb_sql_database.main.name
  partition_key_paths   = ["/day"]
  partition_key_version = 2
  throughput            = 400
  default_ttl           = var.retention_days * 86400

  indexing_policy {
    indexing_mode = "consistent"

    included_path {
      path = "/*"
    }

    composite_index {
      index {
        path  = "/customer_id"
        order = "Ascending"
      }
      index {
        path  = "/created_at"
        order = "Descending"
      }
    }
  }
}
