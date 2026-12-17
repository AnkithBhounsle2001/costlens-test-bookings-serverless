"""Handler tests. AWS is replaced by small fakes, so no account, network or AWS SDK is needed."""
import importlib.util
import json
import sys
import types
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

SRC = Path(__file__).resolve().parents[1] / "src"


class FakeTable:
    page_size = 2

    def __init__(self):
        self.items, self.scans = {}, 0

    def put_item(self, Item):
        self.items[(Item["day"], Item["booking_id"])] = Item

    def get_item(self, Key):
        item = self.items.get((Key["day"], Key["booking_id"]))
        return {"Item": item} if item else {}

    def query(self, ExpressionAttributeValues, Limit, **_):
        return {"Items": [i for (day, _), i in self.items.items() if day == ExpressionAttributeValues[":day"]][:Limit]}

    def scan(self, ExclusiveStartKey=0):
        self.scans += 1
        rows, end = list(self.items.values()), ExclusiveStartKey + self.page_size
        return {"Items": rows[ExclusiveStartKey:end], **({"LastEvaluatedKey": end} if end < len(rows) else {})}


@pytest.fixture
def table():
    return FakeTable()


@pytest.fixture
def load(monkeypatch, table):
    def loader(name):
        boto3 = types.ModuleType("boto3")
        boto3.resource = lambda service: types.SimpleNamespace(Table=lambda table_name: table)
        auth, request = types.ModuleType("botocore.auth"), types.ModuleType("botocore.awsrequest")
        auth.SigV4Auth = request.AWSRequest = object
        for key, module in {"boto3": boto3, "botocore": types.ModuleType("botocore"), "botocore.auth": auth, "botocore.awsrequest": request}.items():
            monkeypatch.setitem(sys.modules, key, module)
        for key, value in {"TABLE_NAME": "t", "RETENTION_DAYS": "7", "EXPORT_WINDOW_SECONDS": "0", "API_URL": "https://api.example/v1/"}.items():
            monkeypatch.setenv(key, value)
        spec = importlib.util.spec_from_file_location(name, SRC / name / "handler.py")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module
    return loader


def call(api, method, resource, **event):
    result = api.handler({"httpMethod": method, "resource": resource, **event}, None)
    return result["statusCode"], json.loads(result["body"])


GOOD = json.dumps({"customer_id": "customer-001", "service": "haircut"})


def test_create_then_read_and_list(load, table):
    api = load("bookings_api")
    status, created = call(api, "POST", "/bookings", body=GOOD)
    assert status == 201 and created["status"] == "confirmed"
    assert created["expires_at"] - datetime.now(timezone.utc).timestamp() == pytest.approx(7 * 86400, abs=5)
    assert call(api, "GET", "/bookings/{booking_id}", pathParameters={"booking_id": created["booking_id"]}) == (200, created)
    assert call(api, "GET", "/bookings", queryStringParameters=None)[1]["bookings"] == [created]
    assert call(api, "GET", "/bookings", queryStringParameters={"day": "2020-01-01"})[1]["bookings"] == []


@pytest.mark.parametrize("body", [None, "", "not json", "[]", "{}", json.dumps({"customer_id": "c"}),
                                  json.dumps({"customer_id": " ", "service": "x"}), json.dumps({"customer_id": 1, "service": "x"}),
                                  json.dumps({"customer_id": "c", "service": "x", "notes": "n" * 1001})])
def test_bad_bookings_are_refused(load, table, body):
    assert call(load("bookings_api"), "POST", "/bookings", body=body)[0] == 400
    assert not table.items


def test_unknown_bookings_days_and_routes(load):
    api = load("bookings_api")
    for booking_id in ("", "nope", "2026-01-01-" + "a" * 32):
        assert call(api, "GET", "/bookings/{booking_id}", pathParameters={"booking_id": booking_id})[0] == 404
    assert call(api, "GET", "/bookings", queryStringParameters={"day": "yesterday"})[0] == 400
    assert call(api, "DELETE", "/bookings")[0] == 404


def test_report_totals_the_last_hour_across_pages(load, table):
    report = load("bookings_report")
    now = datetime.now(timezone.utc)
    for number, (service, hours) in enumerate([("haircut", 0), ("massage", 0), ("haircut", 0), ("haircut", 2), ("massage", 30)]):
        table.put_item({"day": "d", "booking_id": str(number), "service": service, "created_at": (now - timedelta(hours=hours)).isoformat()})
    result = report.handler({}, None)
    assert (result["total"], result["by_service"]) == (3, {"haircut": 2, "massage": 1})
    assert table.scans == 3


def test_load_generator_sends_ten_requests(load, monkeypatch):
    generator, sent = load("load_generator"), []

    def send(method, path, body=None):
        sent.append((method, path))
        return (201, {"booking_id": "b1"}) if method == "POST" else (200, {})
    monkeypatch.setattr(generator, "send", send)
    assert generator.handler({}, None) == {"sent": 10}
    assert sent == [("POST", "/bookings")] + [("GET", "/bookings/b1")] * 8 + [("GET", "/bookings")]


def test_load_generator_reports_failures(load, monkeypatch):
    generator = load("load_generator")
    monkeypatch.setattr(generator, "send", lambda *a, **k: (403, {}))
    with pytest.raises(RuntimeError, match="2 of 2 requests failed"):
        generator.handler({}, None)
