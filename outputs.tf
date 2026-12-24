output "api_url" {
  description = "Where the load generator sends its requests."
  value       = local.api_url
}

output "api_app_id" {
  description = "Audience for tokens that call the API."
  value       = azuread_application.api.client_id
}

output "resource_group" {
  value = local.resource_group_name
}

output "function_apps" {
  description = "Function app names, used when uploading code."
  value       = merge({ for key, app in azurerm_function_app_flex_consumption.app : key => app.name }, { loadgen = azurerm_function_app_flex_consumption.loadgen.name })
}

output "tags" {
  value = local.tags
}
