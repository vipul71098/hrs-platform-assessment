#!/usr/bin/env bash
# One-command local demo: kind cluster (stand-in for EKS), tenant namespaces,
# OTel collector agent + gateway, and the sample app with load in each tenant.
# Needs Docker, kind, kubectl, helm and 3_observability/.env (see .env.example).
# Tear down: kind delete cluster --name hrs-obs
set -euo pipefail
cd "$(dirname "$0")/.."

set -a; source .env; set +a
: "${NEW_RELIC_LICENSE_KEY:?set NEW_RELIC_LICENSE_KEY in 3_observability/.env}"

CLUSTER=hrs-obs
CHART_VERSION=0.185.0
IMAGE=hrs/sample-app:0.1.1
TENANTS="team-booking team-search team-payments"

kind get clusters | grep -qx "$CLUSTER" || kind create cluster --name "$CLUSTER"
kubectl config use-context "kind-$CLUSTER" >/dev/null
kubectl apply -f k8s/namespaces.yaml

# License keys go into a Secret only the gateway mounts (piped, never printed).
case "${NEW_RELIC_REGION:-EU}" in
  EU) OTLP_ENDPOINT=https://otlp.eu01.nr-data.net:4317; UI=https://one.eu.newrelic.com ;;
  US) OTLP_ENDPOINT=https://otlp.nr-data.net:4317; UI=https://one.newrelic.com ;;
  *) echo "NEW_RELIC_REGION must be EU or US" >&2; exit 1 ;;
esac
kubectl -n observability create secret generic newrelic-license \
  --from-literal=otlp-endpoint="$OTLP_ENDPOINT" \
  --from-literal=default="$NEW_RELIC_LICENSE_KEY" \
  --from-literal=team-payments="${NEW_RELIC_LICENSE_KEY_PAYMENTS:-$NEW_RELIC_LICENSE_KEY}" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null

helm repo add open-telemetry https://open-telemetry.github.io/opentelemetry-helm-charts >/dev/null 2>&1 || true
helm repo update open-telemetry >/dev/null
for c in gateway agent; do
  helm upgrade --install "otel-$c" open-telemetry/opentelemetry-collector --version "$CHART_VERSION" \
    -n observability -f "collector/$c-values.yaml" --wait --timeout 5m
done

docker build -q -t "$IMAGE" sample-app
kind load docker-image "$IMAGE" --name "$CLUSTER"

# tenant  error-rate  slow-rate   (team-search misbehaves on purpose to show SLO burn and alerts)
while read -r tenant err slow; do
  sed -e "s/__TENANT__/$tenant/g" -e "s/__ERROR_RATE__/$err/" -e "s/__SLOW_RATE__/$slow/" sample-app/k8s.yaml | kubectl apply -f -
done <<'EOF'
team-booking  0.002 0.03
team-search   0.04  0.12
team-payments 0.002 0.02
EOF

for t in $TENANTS; do
  kubectl -n "$t" wait --for=condition=Available deployment --all --timeout=180s
done
kubectl get pods -n observability
echo "Data shows up in New Relic within ~2 minutes: $UI"
