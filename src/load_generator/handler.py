"""Load generator: behaves like a few users of the Bookings API. Each run sends 10 signed requests."""
import json
import os
import random
import urllib.error
import urllib.request

import boto3
from botocore.auth import SigV4Auth
from botocore.awsrequest import AWSRequest

API_URL = os.environ["API_URL"].rstrip("/")
READS = 8
SERVICES = ("haircut", "massage", "physiotherapy", "dental check", "yoga class")


def send(method, path, body=None):
    """Sign one request with this function's own role and return the status and the JSON answer."""
    session = boto3.Session()
    data = json.dumps(body).encode() if body is not None else None
    headers = {"Content-Type": "application/json"} if data else {}
    signed = AWSRequest(method=method, url=API_URL + path, data=data, headers=headers)
    SigV4Auth(session.get_credentials().get_frozen_credentials(), "execute-api", session.region_name).add_auth(signed)
    request = urllib.request.Request(signed.url, data=data, headers=dict(signed.headers.items()), method=method)
    try:
        with urllib.request.urlopen(request, timeout=15) as response:
            return response.status, json.load(response)
    except urllib.error.HTTPError as error:
        return error.code, {}


def handler(event, context):
    booking = {"customer_id": f"customer-{random.randint(1, 200):03d}", "service": random.choice(SERVICES),
               "notes": "Please send a reminder one day before the appointment. " * 4}
    status, created = send("POST", "/bookings", booking)
    statuses = [status]
    if status == 201:
        statuses += [send("GET", "/bookings/" + created["booking_id"])[0] for _ in range(READS)]
    statuses.append(send("GET", "/bookings")[0])
    failed = [s for s in statuses if not 200 <= s < 300]
    print(json.dumps({"sent": len(statuses), "failed": len(failed)}))
    if failed:
        raise RuntimeError(f"{len(failed)} of {len(statuses)} requests failed: {sorted(set(failed))}")
    return {"sent": len(statuses)}
