"""Demo checkout service that exposes Prometheus metrics, standard library only.

It generates its own steady background traffic so dashboards fill in without a
load tool. Raise the error rate or latency at runtime to watch the SLO burn:

    curl "localhost:8000/chaos?error_rate=0.05"      # 5% of requests fail
    curl "localhost:8000/chaos?slow_rate=0.2"        # 20% of requests take ~600 ms
    curl "localhost:8000/chaos?error_rate=0&slow_rate=0"   # back to healthy
"""

import random
import threading
import time
from collections import defaultdict
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

SERVICE = "checkout"
BUCKETS = [0.05, 0.1, 0.2, 0.3, 0.5, 1.0, 2.5, float("inf")]
REQUESTS_PER_SECOND = 20

state = {"error_rate": 0.001, "slow_rate": 0.005}
counts = defaultdict(int)            # code -> count
buckets = defaultdict(int)           # le -> count
duration_sum = 0.0
lock = threading.Lock()


def observe(code: int, seconds: float) -> None:
    global duration_sum
    with lock:
        counts[code] += 1
        duration_sum += seconds
        for le in BUCKETS:
            if seconds <= le:
                buckets[le] += 1


def simulate_request(rng: random.Random) -> None:
    latency = rng.lognormvariate(-3.2, 0.4)  # ~40 ms typical
    if rng.random() < state["slow_rate"]:
        latency += 0.6
    code = 500 if rng.random() < state["error_rate"] else 200
    observe(code, latency)


def traffic_loop() -> None:
    rng = random.Random()
    while True:
        for _ in range(REQUESTS_PER_SECOND):
            simulate_request(rng)
        time.sleep(1)


def render_metrics() -> str:
    lines = [
        "# HELP http_requests_total Requests handled, by status code.",
        "# TYPE http_requests_total counter",
    ]
    with lock:
        for code, n in sorted(counts.items()):
            lines.append(f'http_requests_total{{service="{SERVICE}",code="{code}"}} {n}')
        lines += [
            "# HELP http_request_duration_seconds Request latency.",
            "# TYPE http_request_duration_seconds histogram",
        ]
        for le in BUCKETS:
            label = "+Inf" if le == float("inf") else str(le)
            lines.append(f'http_request_duration_seconds_bucket{{service="{SERVICE}",le="{label}"}} {buckets[le]}')
        total = sum(counts.values())
        lines.append(f'http_request_duration_seconds_sum{{service="{SERVICE}"}} {duration_sum:.6f}')
        lines.append(f'http_request_duration_seconds_count{{service="{SERVICE}"}} {total}')
    return "\n".join(lines) + "\n"


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlparse(self.path)
        if url.path == "/metrics":
            return self._send(200, render_metrics(), "text/plain; version=0.0.4")
        if url.path == "/chaos":
            for key, values in parse_qs(url.query).items():
                if key in state:
                    state[key] = max(0.0, min(1.0, float(values[0])))
            return self._send(200, f"{state}\n")
        if url.path == "/health":
            return self._send(200, "ok\n")
        return self._send(404, "not found\n")

    def _send(self, code, body, ctype="text/plain"):
        data = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *_):
        pass


if __name__ == "__main__":
    threading.Thread(target=traffic_loop, daemon=True).start()
    print("demo checkout metrics on http://0.0.0.0:8000/metrics")
    ThreadingHTTPServer(("0.0.0.0", 8000), Handler).serve_forever()
