"""Bookings report: every 5 minutes, totals the last hour's bookings by service."""
import json
import logging
import os
import time
from collections import Counter
from datetime import datetime, timedelta, timezone

import azure.functions as func
from azure.cosmos import CosmosClient
from azure.identity import DefaultAzureCredential

app = func.FunctionApp()


def container():
    client = CosmosClient(os.environ["COSMOS_ENDPOINT"], credential=DefaultAzureCredential())
    return client.get_database_client(os.environ["COSMOS_DATABASE"]).get_container_client(os.environ["COSMOS_CONTAINER"])


def build_report(items):
    started = time.monotonic()
    since = (datetime.now(timezone.utc) - timedelta(hours=1)).isoformat()
    totals = Counter(item["service"] for item in items if item["created_at"] >= since)
    report = {"report": "bookings_last_hour", "since": since, "total": sum(totals.values()), "by_service": dict(sorted(totals.items()))}
    # The report is published when the export window closes.
    time.sleep(max(0.0, float(os.environ["EXPORT_WINDOW_SECONDS"]) - (time.monotonic() - started)))
    return report


@app.timer_trigger(schedule="0 */5 * * * *", arg_name="timer", run_on_startup=False)
def report(timer: func.TimerRequest) -> None:
    if os.environ.get("TRAFFIC_ENABLED", "true") != "true":
        return
    items = container().query_items(query="SELECT * FROM c", enable_cross_partition_query=True)
    logging.info(json.dumps(build_report(items)))
