"""Bookings API: create a booking, read one, and list a day's bookings."""
import base64
import json
import os
import re
import time
import uuid
from datetime import datetime, timezone

import boto3

TABLE = boto3.resource("dynamodb").Table(os.environ["TABLE_NAME"])
RETENTION_SECONDS = int(os.environ["RETENTION_DAYS"]) * 86400

DAY = re.compile(r"\d{4}-\d{2}-\d{2}")
BOOKING_ID = re.compile(r"(\d{4}-\d{2}-\d{2})-[0-9a-f]{32}")
LIMITS = {"customer_id": 64, "service": 64, "notes": 1000}  # longest accepted text per field
MAX_LIST = 50


def respond(status, body):
    return {"statusCode": status, "headers": {"Content-Type": "application/json"}, "body": json.dumps(body, default=int)}


def read_body(event):
    raw = event.get("body") or ""
    if event.get("isBase64Encoded"):
        raw = base64.b64decode(raw).decode()
    data = json.loads(raw)
    if not isinstance(data, dict):
        raise ValueError("Send a JSON object.")
    fields = {}
    for name, longest in LIMITS.items():
        value = data.get(name, "" if name == "notes" else None)
        if not isinstance(value, str) or len(value) > longest or (name != "notes" and not value.strip()):
            raise ValueError(f"{name} must be text of up to {longest} characters.")
        fields[name] = value
    return fields


def create(event):
    try:
        fields = read_body(event)
    except ValueError as error:  # includes invalid JSON and invalid text encoding
        return respond(400, {"error": str(error)})
    now = datetime.now(timezone.utc)
    day = now.strftime("%Y-%m-%d")
    item = {**fields, "day": day, "booking_id": f"{day}-{uuid.uuid4().hex}", "created_at": now.isoformat(),
            "status": "confirmed", "expires_at": int(time.time()) + RETENTION_SECONDS}
    TABLE.put_item(Item=item)
    return respond(201, item)


def read(event):
    booking_id = (event.get("pathParameters") or {}).get("booking_id", "")
    match = BOOKING_ID.fullmatch(booking_id)
    item = TABLE.get_item(Key={"day": match[1], "booking_id": booking_id}).get("Item") if match else None
    return respond(200, item) if item else respond(404, {"error": "Booking not found."})


def list_day(event):
    day = (event.get("queryStringParameters") or {}).get("day") or datetime.now(timezone.utc).strftime("%Y-%m-%d")
    if not DAY.fullmatch(day):
        return respond(400, {"error": "day must look like 2026-01-31."})
    found = TABLE.query(KeyConditionExpression="#day = :day", ExpressionAttributeNames={"#day": "day"},
                        ExpressionAttributeValues={":day": day}, Limit=MAX_LIST)
    return respond(200, {"day": day, "bookings": found["Items"]})


ROUTES = {("POST", "/bookings"): create, ("GET", "/bookings"): list_day, ("GET", "/bookings/{booking_id}"): read}


def handler(event, context):
    route = ROUTES.get((event.get("httpMethod"), event.get("resource")))
    result = route(event) if route else respond(404, {"error": "Unknown route."})
    print(json.dumps({"method": event.get("httpMethod"), "route": event.get("resource"), "status": result["statusCode"]}))
    return result
