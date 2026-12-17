resource "aws_api_gateway_rest_api" "bookings" {
  name        = var.product
  description = "Bookings API"

  endpoint_configuration {
    types = ["REGIONAL"]
  }
}

resource "aws_api_gateway_resource" "bookings" {
  rest_api_id = aws_api_gateway_rest_api.bookings.id
  parent_id   = aws_api_gateway_rest_api.bookings.root_resource_id
  path_part   = "bookings"
}

resource "aws_api_gateway_resource" "booking" {
  rest_api_id = aws_api_gateway_rest_api.bookings.id
  parent_id   = aws_api_gateway_resource.bookings.id
  path_part   = "{booking_id}"
}

locals {
  stage = "v1"

  # Built from the API rather than its stage: the stage depends on the functions, and the load generator needs this address.
  api_url = "https://${aws_api_gateway_rest_api.bookings.id}.execute-api.${var.region}.amazonaws.com/${local.stage}"

  routes = {
    create = { method = "POST", resource_id = aws_api_gateway_resource.bookings.id }
    list   = { method = "GET", resource_id = aws_api_gateway_resource.bookings.id }
    read   = { method = "GET", resource_id = aws_api_gateway_resource.booking.id }
  }
}

# Every route needs a request signed with AWS credentials from this account.
resource "aws_api_gateway_method" "route" {
  for_each      = local.routes
  rest_api_id   = aws_api_gateway_rest_api.bookings.id
  resource_id   = each.value.resource_id
  http_method   = each.value.method
  authorization = "AWS_IAM"
}

resource "aws_api_gateway_integration" "route" {
  for_each                = local.routes
  rest_api_id             = aws_api_gateway_rest_api.bookings.id
  resource_id             = each.value.resource_id
  http_method             = aws_api_gateway_method.route[each.key].http_method
  type                    = "AWS_PROXY"
  integration_http_method = "POST"
  uri                     = aws_lambda_function.function["bookings_api"].invoke_arn
}

resource "aws_lambda_permission" "api" {
  statement_id  = "api-gateway"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.function["bookings_api"].function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.bookings.execution_arn}/*"
}

resource "aws_api_gateway_deployment" "v1" {
  rest_api_id = aws_api_gateway_rest_api.bookings.id

  triggers = {
    # Only values set in this file: AWS fills in others later, and they would look like a change.
    routes = sha1(jsonencode([
      local.routes,
      [for m in aws_api_gateway_method.route : m.authorization],
      [for i in aws_api_gateway_integration.route : [i.type, i.integration_http_method, i.uri]],
    ]))
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_api_gateway_stage" "v1" {
  rest_api_id   = aws_api_gateway_rest_api.bookings.id
  deployment_id = aws_api_gateway_deployment.v1.id
  stage_name    = local.stage
}

resource "aws_api_gateway_method_settings" "all" {
  rest_api_id = aws_api_gateway_rest_api.bookings.id
  stage_name  = aws_api_gateway_stage.v1.stage_name
  method_path = "*/*"

  settings {
    throttling_rate_limit  = 10
    throttling_burst_limit = 20
  }
}
