"""Bookings report: totals for the last hour, by service."""
import json
import os
import time
from collections import Counter
from datetime import datetime, timedelta, timezone

import boto3

TABLE = boto3.resource("dynamodb").Table(os.environ["TABLE_NAME"])
EXPORT_WINDOW_SECONDS = float(os.environ["EXPORT_WINDOW_SECONDS"])


def all_bookings():
    request = {}
    while True:
        page = TABLE.scan(**request)
        yield from page["Items"]
        if "LastEvaluatedKey" not in page:
            return
        request["ExclusiveStartKey"] = page["LastEvaluatedKey"]


def handler(event, context):
    started = time.monotonic()
    since = (datetime.now(timezone.utc) - timedelta(hours=1)).isoformat()
    totals = Counter(item["service"] for item in all_bookings() if item["created_at"] >= since)
    report = {"report": "bookings_last_hour", "since": since, "total": sum(totals.values()), "by_service": dict(sorted(totals.items()))}
    # The report is published when the export window closes.
    time.sleep(max(0.0, EXPORT_WINDOW_SECONDS - (time.monotonic() - started)))
    print(json.dumps(report))
    return report
