output "api_url" {
  description = "Address of the API. Requests must be signed."
  value       = aws_api_gateway_stage.v1.invoke_url
}

output "table_name" {
  description = "Bookings table."
  value       = aws_dynamodb_table.bookings.name
}

output "function_names" {
  description = "Lambda functions."
  value       = { for key, function in aws_lambda_function.function : key => function.function_name }
}

output "tags" {
  description = "Tags on every resource."
  value       = local.tags
}
