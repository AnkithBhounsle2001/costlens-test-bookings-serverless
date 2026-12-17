locals {
  functions = {
    bookings_api = {
      name         = "${var.product}-api"
      description  = "Creates and reads bookings"
      architecture = "x86_64"
      memory       = 1024
      timeout      = 15
      environment  = { TABLE_NAME = aws_dynamodb_table.bookings.name, RETENTION_DAYS = "7" }
    }
    bookings_report = {
      name         = "${var.product}-report"
      description  = "Totals recent bookings"
      architecture = "x86_64"
      memory       = 2048
      timeout      = 120
      environment  = { TABLE_NAME = aws_dynamodb_table.bookings.name, EXPORT_WINDOW_SECONDS = "30" }
    }
    load_generator = {
      name         = "${var.product}-load-generator"
      description  = "Acts as the users of the API"
      architecture = "arm64"
      memory       = 128
      timeout      = 60
      environment  = { API_URL = local.api_url }
    }
  }
}

data "archive_file" "function" {
  for_each    = local.functions
  type        = "zip"
  source_file = "${path.module}/src/${each.key}/handler.py"
  output_path = "${path.module}/build/${each.key}.zip"
}

resource "aws_cloudwatch_log_group" "function" {
  for_each          = local.functions
  name              = "/aws/lambda/${each.value.name}"
  retention_in_days = 14
}

resource "aws_lambda_function" "function" {
  for_each         = local.functions
  function_name    = each.value.name
  description      = each.value.description
  role             = aws_iam_role.function[each.key].arn
  runtime          = "python3.13"
  handler          = "handler.handler"
  architectures    = [each.value.architecture]
  memory_size      = each.value.memory
  timeout          = each.value.timeout
  filename         = data.archive_file.function[each.key].output_path
  source_code_hash = data.archive_file.function[each.key].output_base64sha256

  environment {
    variables = each.value.environment
  }

  logging_config {
    log_format = "Text"
    log_group  = aws_cloudwatch_log_group.function[each.key].name
  }

  depends_on = [aws_iam_role_policy.function]
}

# A failed scheduled run is not repeated; the next one follows within minutes.
resource "aws_lambda_function_event_invoke_config" "scheduled" {
  for_each               = toset(["bookings_report", "load_generator"])
  function_name          = aws_lambda_function.function[each.key].function_name
  maximum_retry_attempts = 0
}
