CLUSTER ?= obs-lab
IMAGE   ?= checkout-demo:local

.PHONY: up cluster monitoring app verify grafana prometheus chaos calm down

up: cluster monitoring app  ## create everything

cluster:
	kind create cluster --config kind-config.yaml --name $(CLUSTER)

monitoring:
	helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
	helm repo update
	helm upgrade --install kps prometheus-community/kube-prometheus-stack \
	  --namespace monitoring --create-namespace \
	  --values helm/kube-prometheus-stack-values.yaml --wait --timeout 10m

app:
	docker build -t $(IMAGE) app
	kind load docker-image $(IMAGE) --name $(CLUSTER)
	kubectl apply -f k8s/
	kubectl -n demo rollout status deploy/checkout --timeout 180s

verify:
	./scripts/verify.sh

grafana:  ## http://localhost:3000  (admin / local-lab-only)
	kubectl -n monitoring port-forward svc/kps-grafana 3000:80

prometheus:  ## http://localhost:9090
	kubectl -n monitoring port-forward svc/prometheus-operated 9090:9090

chaos:  ## 30% errors in every pod
	for p in $$(kubectl -n demo get pods -l app=checkout -o name); do \
	  kubectl -n demo exec $$p -- python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/chaos?error_rate=0.3')"; done

calm:
	for p in $$(kubectl -n demo get pods -l app=checkout -o name); do \
	  kubectl -n demo exec $$p -- python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/chaos?error_rate=0.001&slow_rate=0.005')"; done

down:
	kind delete cluster --name $(CLUSTER)
