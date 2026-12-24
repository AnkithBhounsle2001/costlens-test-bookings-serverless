"""Bookings API: HTTP functions behind API Management. Built-in authentication lets only the load generator in."""
import json
import logging
import os

import azure.functions as func
from azure.cosmos import CosmosClient
from azure.cosmos.exceptions import CosmosResourceNotFoundError
from azure.identity import DefaultAzureCredential

import bookings

app = func.FunctionApp(http_auth_level=func.AuthLevel.ANONYMOUS)
_store = None


class Store:
    """The bookings container, with "not found" turned into bookings.NotFound."""

    def __init__(self):
        client = CosmosClient(os.environ["COSMOS_ENDPOINT"], credential=DefaultAzureCredential())
        self.container = client.get_database_client(os.environ["COSMOS_DATABASE"]).get_container_client(os.environ["COSMOS_CONTAINER"])

    def create_item(self, body):
        return self.container.create_item(body=body)

    def read_item(self, item, partition_key):
        try:
            return self.container.read_item(item=item, partition_key=partition_key)
        except CosmosResourceNotFoundError as error:
            raise bookings.NotFound(item) from error

    def query_items(self, query, parameters, partition_key):
        return self.container.query_items(query=query, parameters=parameters, partition_key=partition_key)


def store():
    global _store
    if _store is None:
        _store = Store()
    return _store


def respond(route, result):
    status, body = result
    logging.info(json.dumps({"route": route, "status": status}))
    return func.HttpResponse(json.dumps(body), status_code=status, mimetype="application/json")


@app.route(route="bookings", methods=["POST"])
def create_booking(req: func.HttpRequest) -> func.HttpResponse:
    try:
        raw = req.get_body().decode()
    except UnicodeDecodeError:
        return respond("POST /bookings", (400, {"error": "Send a JSON object."}))
    return respond("POST /bookings", bookings.create(store(), raw))


@app.route(route="bookings", methods=["GET"])
def list_bookings(req: func.HttpRequest) -> func.HttpResponse:
    return respond("GET /bookings", bookings.list_day(store(), req.params.get("day")))


@app.route(route="bookings/{booking_id}", methods=["GET"])
def read_booking(req: func.HttpRequest) -> func.HttpResponse:
    return respond("GET /bookings/{booking_id}", bookings.read(store(), req.route_params.get("booking_id")))
