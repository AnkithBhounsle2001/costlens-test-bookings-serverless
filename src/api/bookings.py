"""Bookings logic: create a booking, read one, and list a day's bookings. No Azure code, so it can be tested on its own."""
import json
import re
import uuid
from datetime import datetime, timezone

DAY = re.compile(r"\d{4}-\d{2}-\d{2}")
BOOKING_ID = re.compile(r"(\d{4}-\d{2}-\d{2})-[0-9a-f]{32}")
LIMITS = {"customer_id": 64, "service": 64, "notes": 1000}  # longest accepted text per field
MAX_LIST = 50


class NotFound(Exception):
    """The store has no such booking."""


def read_body(raw):
    data = json.loads(raw or "")
    if not isinstance(data, dict):
        raise ValueError("Send a JSON object.")
    fields = {}
    for name, longest in LIMITS.items():
        value = data.get(name, "" if name == "notes" else None)
        if not isinstance(value, str) or len(value) > longest or (name != "notes" and not value.strip()):
            raise ValueError(f"{name} must be text of up to {longest} characters.")
        fields[name] = value
    return fields


def public(item):
    """The booking without the database's own fields (those starting with an underscore, and the copy of the ID)."""
    return {key: value for key, value in item.items() if not key.startswith("_") and key != "id"}


def create(store, raw_body):
    try:
        fields = read_body(raw_body)
    except ValueError as error:  # includes invalid JSON and invalid text encoding
        return 400, {"error": str(error)}
    now = datetime.now(timezone.utc)
    day = now.strftime("%Y-%m-%d")
    booking_id = f"{day}-{uuid.uuid4().hex}"
    item = {**fields, "id": booking_id, "day": day, "booking_id": booking_id, "created_at": now.isoformat(), "status": "confirmed"}
    store.create_item(body=item)
    return 201, public(item)


def read(store, booking_id):
    match = BOOKING_ID.fullmatch(booking_id or "")
    if not match:
        return 404, {"error": "Booking not found."}
    try:
        return 200, public(store.read_item(item=booking_id, partition_key=match[1]))
    except NotFound:
        return 404, {"error": "Booking not found."}


def list_day(store, day=None):
    day = day or datetime.now(timezone.utc).strftime("%Y-%m-%d")
    if not DAY.fullmatch(day):
        return 400, {"error": "day must look like 2026-01-31."}
    found = store.query_items(query=f"SELECT TOP {MAX_LIST} * FROM c WHERE c.day = @day",
                              parameters=[{"name": "@day", "value": day}], partition_key=day)
    return 200, {"day": day, "bookings": [public(item) for item in found]}
