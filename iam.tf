# One role per function, with only what that function uses.

locals {
  permissions = {
    bookings_api = {
      actions  = ["dynamodb:PutItem", "dynamodb:GetItem", "dynamodb:Query"]
      resource = aws_dynamodb_table.bookings.arn
    }
    bookings_report = {
      actions  = ["dynamodb:Scan"]
      resource = aws_dynamodb_table.bookings.arn
    }
    load_generator = {
      actions  = ["execute-api:Invoke"]
      resource = "${aws_api_gateway_rest_api.bookings.execution_arn}/${local.stage}/*"
    }
  }
}

resource "aws_iam_role" "function" {
  for_each = local.functions
  name     = each.value.name

  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "lambda.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy" "function" {
  for_each = local.permissions
  name     = "app"
  role     = aws_iam_role.function[each.key].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = each.value.actions, Resource = each.value.resource },
      { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.function[each.key].arn}:*" },
    ]
  })
}

resource "aws_iam_role" "scheduler" {
  name = "${var.product}-scheduler"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "scheduler.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = { StringEquals = { "aws:SourceAccount" = var.account_id } }
    }]
  })
}

resource "aws_iam_role_policy" "scheduler" {
  name = "start-functions"
  role = aws_iam_role.scheduler.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "lambda:InvokeFunction"
      Resource = [for key in keys(local.schedules) : aws_lambda_function.function[key].arn]
    }]
  })
}
