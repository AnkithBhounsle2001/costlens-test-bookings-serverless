resource "aws_dynamodb_table" "bookings" {
  name           = "${var.product}-bookings"
  billing_mode   = "PROVISIONED"
  read_capacity  = 20
  write_capacity = 20
  hash_key       = "day"
  range_key      = "booking_id"

  attribute {
    name = "day"
    type = "S"
  }

  attribute {
    name = "booking_id"
    type = "S"
  }

  attribute {
    name = "customer_id"
    type = "S"
  }

  attribute {
    name = "created_at"
    type = "S"
  }

  global_secondary_index {
    name            = "by-customer"
    projection_type = "ALL"
    read_capacity   = 10
    write_capacity  = 10

    key_schema {
      attribute_name = "customer_id"
      key_type       = "HASH"
    }

    key_schema {
      attribute_name = "created_at"
      key_type       = "RANGE"
    }
  }

  ttl {
    attribute_name = "expires_at"
    enabled        = true
  }
}
