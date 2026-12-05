# k8s-observability-lab

A complete Kubernetes monitoring setup you can run on a laptop: a kind cluster, **Prometheus, Alertmanager and Grafana** (kube-prometheus-stack via Helm), and a demo service with SLO-based alerting. Each piece is configured the way a production setup would be.

On every push, GitHub Actions **builds a real cluster, deploys everything, injects errors and checks that the alert fires**.

## What's in it

| Piece | File | What it shows |
| --- | --- | --- |
| Cluster | `kind-config.yaml` | One control-plane node, one worker |
| Monitoring stack | `helm/kube-prometheus-stack-values.yaml` | Prometheus Operator, Grafana with dashboard sidecar, Alertmanager; control-plane scrapes off for kind |
| Demo service | `app/`, `k8s/10-checkout.yaml` | 2 replicas, readiness and liveness probes, resource limits, non-root, read-only root filesystem, all capabilities dropped, restricted Pod Security |
| Scraping | `ServiceMonitor` in `k8s/10-checkout.yaml` | The operator way: no hand-edited `prometheus.yml` |
| SLO rules | `k8s/20-rules.yaml` | Recording rules for error ratio and p99; error-budget fast-burn, latency, restart-loop and "not scraped" alerts |
| Dashboard | `k8s/30-dashboard.yaml` | Grafana dashboard as a ConfigMap, picked up automatically by the sidecar |

## Run it locally

Needs Docker, kind, kubectl, Helm and make.

```bash
make up          # cluster + monitoring stack + app (about 5 minutes)
make verify      # the same end-to-end check CI runs
make grafana     # http://localhost:3000  (admin / local-lab-only) -> "Checkout (k8s observability lab)"
make chaos       # 30% errors: watch the error ratio cross the burn line and the alert fire
make calm        # back to normal
make down        # delete the cluster
```

## What CI proves on every push

1. **Lint**: manifests validated against Kubernetes 1.31 schemas (kubeconform); alert and recording rules checked with `promtool`.
2. **End to end** on a fresh kind cluster:
   - kube-prometheus-stack installs and becomes ready
   - the app image is built, loaded into kind and rolled out
   - Prometheus scrapes **both** pods through the ServiceMonitor
   - the PrometheusRule groups load and the recording rule returns data
   - 30% errors are injected into each pod; the error ratio rises past the fast-burn threshold (14.4 × 0.1%) and **`CheckoutErrorBudgetFastBurn` goes pending/firing**

## The alerts

| Alert | Fires when | Severity |
| --- | --- | --- |
| CheckoutErrorBudgetFastBurn | 1h **and** 5m error ratio above 14.4 × the 0.1% budget, for 2 min | page |
| CheckoutLatencyHigh | p99 above 500 ms for 10 min | ticket |
| CheckoutPodRestarting | more than 2 restarts in 15 min | ticket |
| CheckoutNotScraped | no checkout target is up for 5 min | page |

The last one is easy to forget: if monitoring loses sight of a service, every other alert for it goes silent.

## Notes

The Grafana password in the values file is for a local cluster only. In a real cluster, use an existing Secret (`grafana.admin.existingSecret`) and an ingress with SSO. All data comes from the made-up demo service.

## License

MIT
