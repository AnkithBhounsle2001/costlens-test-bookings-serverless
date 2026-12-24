"""Load generator: behaves like a few users of the Bookings API. Each run sends 10 requests with a Microsoft Entra token."""
import json
import logging
import os
import random
import urllib.error
import urllib.parse
import urllib.request

import azure.functions as func

app = func.FunctionApp()

READS = 8
SERVICES = ("haircut", "massage", "physiotherapy", "dental check", "yoga class")


def get_token():
    """A token for the API from this app's user-assigned managed identity."""
    query = urllib.parse.urlencode({"api-version": "2019-08-01", "resource": os.environ["API_APP_ID"],
                                    "client_id": os.environ["IDENTITY_CLIENT_ID"]})
    request = urllib.request.Request(f"{os.environ['IDENTITY_ENDPOINT']}?{query}",
                                     headers={"X-IDENTITY-HEADER": os.environ["IDENTITY_HEADER"]})
    with urllib.request.urlopen(request, timeout=15) as response:
        return json.load(response)["access_token"]


def send(token, method, path, body=None):
    """Send one request and return the status and the JSON answer."""
    data = json.dumps(body).encode() if body is not None else None
    headers = {"Authorization": f"Bearer {token}", "Ocp-Apim-Subscription-Key": os.environ["APIM_SUBSCRIPTION_KEY"]}
    if data:
        headers["Content-Type"] = "application/json"
    request = urllib.request.Request(os.environ["API_URL"].rstrip("/") + path, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=15) as response:
            return response.status, json.load(response)
    except urllib.error.HTTPError as error:
        return error.code, {}


def run():
    token = get_token()
    booking = {"customer_id": f"customer-{random.randint(1, 200):03d}", "service": random.choice(SERVICES),
               "notes": "Please send a reminder one day before the appointment. " * 4}
    status, created = send(token, "POST", "/bookings", booking)
    statuses = [status]
    if status == 201:
        statuses += [send(token, "GET", "/bookings/" + created["booking_id"])[0] for _ in range(READS)]
    statuses.append(send(token, "GET", "/bookings")[0])
    failed = [s for s in statuses if not 200 <= s < 300]
    logging.info(json.dumps({"sent": len(statuses), "failed": len(failed)}))
    if failed:
        raise RuntimeError(f"{len(failed)} of {len(statuses)} requests failed: {sorted(set(failed))}")
    return {"sent": len(statuses)}


@app.timer_trigger(schedule="0 * * * * *", arg_name="timer", run_on_startup=False)
def loadgen(timer: func.TimerRequest) -> None:
    if os.environ.get("TRAFFIC_ENABLED", "true") == "true":
        run()
