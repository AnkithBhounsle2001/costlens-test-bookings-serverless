locals {
  schedules = {
    load_generator  = "rate(1 minute)"
    bookings_report = "rate(5 minutes)"
  }
}

# Schedules cannot carry tags, so the group carries them.
resource "aws_scheduler_schedule_group" "bookings" {
  name = var.product
}

resource "aws_scheduler_schedule" "function" {
  for_each            = local.schedules
  name                = local.functions[each.key].name
  group_name          = aws_scheduler_schedule_group.bookings.name
  schedule_expression = each.value
  state               = var.traffic_enabled ? "ENABLED" : "DISABLED"

  flexible_time_window {
    mode = "OFF"
  }

  target {
    arn      = aws_lambda_function.function[each.key].arn
    role_arn = aws_iam_role.scheduler.arn

    retry_policy {
      maximum_retry_attempts       = 0
      maximum_event_age_in_seconds = 60
    }
  }

  depends_on = [aws_iam_role_policy.scheduler, aws_api_gateway_stage.v1]
}
