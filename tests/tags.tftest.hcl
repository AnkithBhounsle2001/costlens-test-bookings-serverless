# Checks the mandatory tags and the sign-in on the API. AWS is mocked, so no account is needed.
mock_provider "aws" {}

variables {
  account_id   = "000000000000"
  budget_email = "someone@example.com"
}

run "all_mandatory_tags_are_set" {
  command = plan

  assert {
    condition = toset(keys(output.tags)) == toset([
      "env", "owner", "product", "cost-center", "backup", "managed-by", "auto-stop", "expiration-date"
    ])
    error_message = "The set of mandatory tags changed."
  }

  assert {
    condition     = alltrue([for value in values(output.tags) : length(value) > 0])
    error_message = "A mandatory tag is empty."
  }

  assert {
    condition     = output.tags["managed-by"] == "terraform" && contains(["true", "false"], output.tags["backup"]) && contains(["true", "false"], output.tags["auto-stop"])
    error_message = "managed-by, backup or auto-stop has a value that is not allowed."
  }
}

run "every_route_needs_a_signed_request" {
  command = plan

  assert {
    condition     = alltrue([for route in aws_api_gateway_method.route : route.authorization == "AWS_IAM"])
    error_message = "A route can be called without signing in."
  }
}

run "traffic_can_be_stopped" {
  command = plan

  variables {
    traffic_enabled = false
  }

  assert {
    condition     = alltrue([for schedule in aws_scheduler_schedule.function : schedule.state == "DISABLED"])
    error_message = "A schedule still runs."
  }
}

run "unknown_env_is_refused" {
  command = plan

  variables {
    env = "test"
  }

  expect_failures = [var.env]
}

run "bad_expiration_date_is_refused" {
  command = plan

  variables {
    expiration_date = "2027-13-45"
  }

  expect_failures = [var.expiration_date]
}

run "empty_owner_and_cost_center_are_refused" {
  command = plan

  variables {
    owner       = " "
    cost_center = ""
  }

  expect_failures = [var.owner, var.cost_center]
}
