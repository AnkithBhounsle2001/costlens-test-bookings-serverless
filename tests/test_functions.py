"""Function tests. Azure is replaced by small fakes, so no subscription, network or Azure SDK is needed."""
import importlib.util
import json
import sys
import types
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

SRC = Path(__file__).resolve().parents[1] / "src"


class FakeContainer:
    """Keeps items by (partition, id), like the bookings container."""

    def __init__(self):
        self.items, self.queries = {}, []

    def create_item(self, body):
        self.items[(body["day"], body["id"])] = {**body, "_rid": "x", "_ts": 1}

    def read_item(self, item, partition_key):
        if (partition_key, item) not in self.items:
            raise sys.modules["azure.cosmos.exceptions"].CosmosResourceNotFoundError(item)
        return self.items[(partition_key, item)]

    def query_items(self, query, parameters=None, partition_key=None, enable_cross_partition_query=False):
        self.queries.append((query, partition_key, enable_cross_partition_query))
        day = parameters[0]["value"] if parameters else None
        return [i for (d, _), i in self.items.items() if day is None or d == day]


class Request:
    def __init__(self, body=b"", params=None, route_params=None):
        self.body, self.params, self.route_params = body, params or {}, route_params or {}

    def get_body(self):
        return self.body


def fake_azure(container):
    """Fake azure.functions, azure.cosmos and azure.identity modules."""
    functions = types.ModuleType("azure.functions")

    class FunctionApp:
        def __init__(self, **_):
            pass

        def route(self, **_):
            return lambda f: f

        def timer_trigger(self, **_):
            return lambda f: f

    class HttpResponse:
        def __init__(self, body, status_code, mimetype):
            self.status_code, self.json = status_code, json.loads(body)

    functions.FunctionApp, functions.HttpResponse = FunctionApp, HttpResponse
    functions.AuthLevel = types.SimpleNamespace(ANONYMOUS="anonymous")
    functions.HttpRequest = functions.TimerRequest = object

    cosmos, exceptions, identity = (types.ModuleType(n) for n in ("azure.cosmos", "azure.cosmos.exceptions", "azure.identity"))
    exceptions.CosmosResourceNotFoundError = type("CosmosResourceNotFoundError", (Exception,), {})
    database = types.SimpleNamespace(get_container_client=lambda name: container)
    cosmos.CosmosClient = lambda endpoint, credential: types.SimpleNamespace(get_database_client=lambda name: database)
    identity.DefaultAzureCredential = lambda: None
    return {"azure": types.ModuleType("azure"), "azure.functions": functions, "azure.cosmos": cosmos,
            "azure.cosmos.exceptions": exceptions, "azure.identity": identity}


@pytest.fixture
def container():
    return FakeContainer()


@pytest.fixture
def load(monkeypatch, container):
    def loader(app):
        for name, module in fake_azure(container).items():
            monkeypatch.setitem(sys.modules, name, module)
        monkeypatch.syspath_prepend(str(SRC / app))
        monkeypatch.delitem(sys.modules, "bookings", raising=False)
        settings = {"COSMOS_ENDPOINT": "https://db.example", "COSMOS_DATABASE": "bookings", "COSMOS_CONTAINER": "bookings",
                    "EXPORT_WINDOW_SECONDS": "0", "API_URL": "https://api.example/v1/", "API_APP_ID": "app",
                    "IDENTITY_CLIENT_ID": "loadgen", "APIM_SUBSCRIPTION_KEY": "key", "TRAFFIC_ENABLED": "true"}
        for key, value in settings.items():
            monkeypatch.setenv(key, value)
        spec = importlib.util.spec_from_file_location(f"{app}_function_app", SRC / app / "function_app.py")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module
    return loader


GOOD = json.dumps({"customer_id": "customer-001", "service": "haircut"}).encode()


def test_create_then_read_and_list(load, container):
    api = load("api")
    created = api.create_booking(Request(GOOD))
    assert created.status_code == 201 and created.json["status"] == "confirmed"
    assert not any(key.startswith("_") or key == "id" for key in created.json)
    booking_id = created.json["booking_id"]
    read = api.read_booking(Request(route_params={"booking_id": booking_id}))
    assert (read.status_code, read.json) == (200, created.json)
    assert api.list_bookings(Request()).json["bookings"] == [created.json]
    assert api.list_bookings(Request(params={"day": "2020-01-01"})).json["bookings"] == []
    assert all(partition is not None for _, partition, _ in container.queries), "Listing a day must stay in one partition."


@pytest.mark.parametrize("body", [b"", b"not json", b"[]", b"{}", b"\xff", json.dumps({"customer_id": "c"}).encode(),
                                  json.dumps({"customer_id": " ", "service": "x"}).encode(),
                                  json.dumps({"customer_id": 1, "service": "x"}).encode(),
                                  json.dumps({"customer_id": "c", "service": "x", "notes": "n" * 1001}).encode()])
def test_bad_bookings_are_refused(load, container, body):
    assert load("api").create_booking(Request(body)).status_code == 400
    assert not container.items


def test_unknown_bookings_and_days(load):
    api = load("api")
    for booking_id in ("", "nope", "2026-01-01-" + "a" * 32):
        assert api.read_booking(Request(route_params={"booking_id": booking_id})).status_code == 404
    assert api.list_bookings(Request(params={"day": "yesterday"})).status_code == 400


def test_report_totals_the_last_hour(load, container):
    report = load("report")
    now = datetime.now(timezone.utc)
    for number, (service, hours) in enumerate([("haircut", 0), ("massage", 0), ("haircut", 0), ("haircut", 2), ("massage", 30)]):
        container.create_item({"day": "d", "id": str(number), "service": service, "created_at": (now - timedelta(hours=hours)).isoformat()})
    result = report.build_report(container.query_items("SELECT * FROM c", enable_cross_partition_query=True))
    assert (result["total"], result["by_service"]) == (3, {"haircut": 2, "massage": 1})


def test_report_and_traffic_stop_when_turned_off(load, container, monkeypatch):
    report, generator = load("report"), load("loadgen")
    monkeypatch.setenv("TRAFFIC_ENABLED", "false")
    monkeypatch.setattr(generator, "run", lambda: pytest.fail("The load generator ran."))
    report.report(None)
    generator.loadgen(None)
    assert not container.queries


def test_load_generator_sends_ten_requests_with_token_and_key(load, monkeypatch):
    generator, sent = load("loadgen"), []
    monkeypatch.setattr(generator, "get_token", lambda: "token")

    def send(token, method, path, body=None):
        sent.append((token, method, path))
        return (201, {"booking_id": "b1"}) if method == "POST" else (200, {})
    monkeypatch.setattr(generator, "send", send)
    assert generator.run() == {"sent": 10}
    assert sent == [("token", "POST", "/bookings")] + [("token", "GET", "/bookings/b1")] * 8 + [("token", "GET", "/bookings")]


def test_load_generator_request_headers(load, monkeypatch):
    generator, seen = load("loadgen"), {}

    class Response:
        status = 200

        def __enter__(self):
            return self

        def __exit__(self, *_):
            return False

        def read(self, *_):
            return b"{}"

    def urlopen(request, timeout):
        seen.update(url=request.full_url, headers=dict(request.header_items()))
        return Response()
    monkeypatch.setattr(generator.urllib.request, "urlopen", urlopen)
    assert generator.send("token", "GET", "/bookings")[0] == 200
    assert seen["url"] == "https://api.example/v1/bookings"
    assert seen["headers"]["Authorization"] == "Bearer token"
    assert seen["headers"]["Ocp-apim-subscription-key"] == "key"


def test_load_generator_reports_failures(load, monkeypatch):
    generator = load("loadgen")
    monkeypatch.setattr(generator, "get_token", lambda: "token")
    monkeypatch.setattr(generator, "send", lambda *a, **k: (401, {}))
    with pytest.raises(RuntimeError, match="2 of 2 requests failed"):
        generator.run()
