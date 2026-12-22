#!/usr/bin/env bash
# Live GitOps demo on the kind cluster from 3_observability (scripts/up.sh).
# Installs Argo CD, hands team-booking's namespace to it, then proves:
#   1. Git is the source of truth (synced + healthy)
#   2. drift is reverted (self-heal)
#   3. a tenant cannot deploy into another team's namespace
#   4. a tenant cannot ship a NetworkPolicy through Git
# Needs: kind cluster hrs-obs running, this folder pushed to main.
set -euo pipefail
cd "$(dirname "$0")"

CTX=kind-hrs-obs
REPO=https://github.com/vipul71098/hrs-platform-assessment.git
k() { kubectl --context "$CTX" "$@"; }
fails=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; fails=$((fails + 1)); }

# Wait up to $1 seconds for command "$2" to succeed.
wait_for() { local t=$1; shift; for _ in $(seq "$t"); do eval "$1" >/dev/null 2>&1 && return 0; sleep 1; done; return 1; }

echo "== Installing Argo CD (same chart version as shared-cluster-services)"
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update argo >/dev/null
helm upgrade --install argo-cd argo/argo-cd --version 10.20.12 \
  --kube-context "$CTX" -n argocd --create-namespace --wait \
  --set dex.enabled=false --set notifications.enabled=false \
  --set 'configs.params.server\.insecure=true' >/dev/null

echo "== Applying team-booking AppProject + root Application"
k apply -f argocd.yaml >/dev/null

app() { k -n argocd get application "$1" -o json 2>/dev/null; }
synced='app team-booking-root | grep -q "\"status\": \"Synced\"" && app team-booking-root | grep -q "\"status\": \"Healthy\""'
if wait_for 180 "$synced"; then
  pass "team-booking is Synced and Healthy from Git"
else
  fail "team-booking not Synced/Healthy (is gitops-demo pushed to main?)"
  app team-booking-root | grep -m3 '"message"' || true
fi

echo "== Drift: deleting deployment/loadgen by hand"
k -n team-booking delete deployment loadgen --wait=false >/dev/null
sleep 2
if wait_for 90 "k -n team-booking get deployment loadgen"; then
  pass "Argo CD recreated loadgen (self-heal)"
else
  fail "loadgen was not recreated"
fi

echo "== Guardrail: deploying into team-search from team-booking's project"
k apply -f - >/dev/null <<EOF
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata: { name: team-booking-escape, namespace: argocd }
spec:
  project: team-booking
  source: { repoURL: $REPO, targetRevision: main, path: 2_infrastructure/gitops-demo/tenants/local/team-booking }
  destination: { server: https://kubernetes.default.svc, namespace: team-search }
  syncPolicy: { automated: {} }
EOF
if wait_for 60 'app team-booking-escape | grep -qiE "not permitted|do not match"'; then
  pass "Argo CD refused a destination outside team-booking"
  app team-booking-escape | grep -m1 -iE "not permitted|do not match" | sed 's/^ */      /'
else
  fail "cross-namespace deploy was not refused"
fi
k -n argocd delete application team-booking-escape --wait=false >/dev/null

echo "== Guardrail: shipping a NetworkPolicy through Git"
k apply -f - >/dev/null <<EOF
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata: { name: team-booking-netpol, namespace: argocd }
spec:
  project: team-booking
  source: { repoURL: $REPO, targetRevision: main, path: 2_infrastructure/gitops-demo/attempts }
  destination: { server: https://kubernetes.default.svc, namespace: team-booking }
  syncPolicy: { automated: {} }
EOF
if wait_for 90 'app team-booking-netpol | grep -qi "not permitted"' && ! k -n team-booking get networkpolicy allow-everything >/dev/null 2>&1; then
  pass "Argo CD refused the NetworkPolicy; nothing reached the cluster"
  app team-booking-netpol | grep -m1 -i "not permitted" | sed 's/^ */      /'
else
  fail "NetworkPolicy was not refused"
fi
k -n argocd delete application team-booking-netpol --wait=false >/dev/null

echo
echo "UI:       kubectl --context $CTX -n argocd port-forward svc/argo-cd-argocd-server 18080:80  -> http://localhost:18080"
echo "Login:    admin / \$(kubectl --context $CTX -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)"
[ "$fails" -eq 0 ] && echo "All checks passed." || { echo "$fails check(s) failed."; exit 1; }
