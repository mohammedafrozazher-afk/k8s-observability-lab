#!/usr/bin/env bash
# End-to-end check: Prometheus scrapes the app, rules are loaded, and injected errors raise the fast-burn alert.
# Used by CI and runnable locally after `make up`.
set -euo pipefail

PROM_PORT=${PROM_PORT:-9090}
kubectl -n monitoring port-forward svc/prometheus-operated "$PROM_PORT:9090" >/tmp/pf.log 2>&1 &
PF=$!
trap 'kill $PF 2>/dev/null || true' EXIT
sleep 5

q() { curl -sf --get "http://localhost:$PROM_PORT/api/v1/query" --data-urlencode "query=$1" | python3 -c 'import json,sys; r=json.load(sys.stdin)["data"]["result"]; print(r[0]["value"][1] if r else "none")'; }
wait_for() {  # wait_for <description> <timeout seconds> <command...>
  local desc=$1 timeout=$2; shift 2
  for _ in $(seq 1 $((timeout / 10))); do
    if "$@"; then echo "ok: $desc"; return 0; fi
    sleep 10
  done
  echo "FAILED: $desc"; return 1
}

targets_up() { [ "$(q 'sum(up{job="checkout",namespace="demo"})')" = "2" ]; }
rules_loaded() { curl -sf "http://localhost:$PROM_PORT/api/v1/rules" | grep -q '"name":"checkout-alerts"'; }
ratio_present() { [ "$(q 'checkout:error_ratio:rate5m')" != "none" ]; }

wait_for "Prometheus scrapes both checkout pods" 300 targets_up
wait_for "PrometheusRule groups are loaded" 180 rules_loaded
wait_for "recording rule checkout:error_ratio:rate5m has data" 240 ratio_present
echo "baseline error ratio: $(q 'checkout:error_ratio:rate5m')"

echo "injecting 30% errors into every checkout pod"
for pod in $(kubectl -n demo get pods -l app=checkout -o name); do
  kubectl -n demo exec "$pod" -- python -c "import urllib.request; print(urllib.request.urlopen('http://127.0.0.1:8000/chaos?error_rate=0.3').read().decode())"
done

burning() { python3 -c "import sys; v='$(q 'checkout:error_ratio:rate5m')'; sys.exit(0 if v != 'none' and float(v) > 0.0144 else 1)"; }
alert_active() { curl -sf "http://localhost:$PROM_PORT/api/v1/alerts" | grep -q 'CheckoutErrorBudgetFastBurn'; }

wait_for "error ratio rises above the fast-burn threshold" 300 burning
echo "error ratio now: $(q 'checkout:error_ratio:rate5m')"
wait_for "CheckoutErrorBudgetFastBurn alert is pending or firing" 300 alert_active
curl -sf "http://localhost:$PROM_PORT/api/v1/alerts" > /tmp/alerts.json
python3 - <<'PY'
import json
for a in json.load(open("/tmp/alerts.json"))["data"]["alerts"]:
    name = a["labels"]["alertname"]
    if name.startswith("Checkout"):
        print(f"  {a['state']:>8}  {name}")
PY

echo "restoring normal error rate"
for pod in $(kubectl -n demo get pods -l app=checkout -o name); do
  kubectl -n demo exec "$pod" -- python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/chaos?error_rate=0.001')"
done
echo "all checks passed"
