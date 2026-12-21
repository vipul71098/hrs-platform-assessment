# Sample tenant service that produces realistic telemetry for the demo.
# No OTel code here: opentelemetry-instrument (Dockerfile CMD) auto-instruments
# Flask and logging, and exports traces, metrics and logs over OTLP.
# ERROR_RATE / SLOW_RATE let each tenant behave differently, so SLOs and
# alerts have something to show.
import logging
import os
import random
import time

from flask import Flask, abort

# The OTel logging instrumentation already put its handler on the root logger,
# so basicConfig would be a no-op: set the level and stdout handler directly.
logging.getLogger().setLevel(logging.INFO)
logging.getLogger().addHandler(logging.StreamHandler())
log = logging.getLogger("sample-app")
app = Flask(__name__)

ERROR_RATE = float(os.getenv("ERROR_RATE", "0.01"))
SLOW_RATE = float(os.getenv("SLOW_RATE", "0.05"))


@app.get("/healthz")
def healthz():
    return "ok"


@app.get("/api/orders")
def orders():
    delay = random.uniform(0.01, 0.08)
    if random.random() < SLOW_RATE:
        delay += random.uniform(0.4, 1.2)  # slow dependency
    time.sleep(delay)
    if random.random() < ERROR_RATE:
        log.error("order lookup failed: downstream timeout")
        abort(500)
    log.info("order lookup ok in %.0f ms", delay * 1000)
    return {"status": "ok"}
