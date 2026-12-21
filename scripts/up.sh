#!/usr/bin/env bash
# Creates the whole platform on your laptop:
# kind cluster -> Calico (network policies) -> metrics-server (autoscaling)
# -> Argo CD -> root app. After that, Argo CD deploys everything from Git.
set -euo pipefail

CLUSTER=platform
CALICO_VERSION=v3.28.2
ARGOCD_VERSION=v2.13.1
METRICS_SERVER_VERSION=v0.7.2
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"

step() { printf "\n\033[1;34m==> %s\033[0m\n" "$*"; }

for bin in docker kind kubectl; do
  command -v "$bin" >/dev/null || { echo "Missing '$bin'. See README > Prerequisites."; exit 1; }
done

step "1/6 Creating kind cluster '$CLUSTER' (1 control plane + 2 workers)"
if grep -qx "$CLUSTER" <<<"$(kind get clusters 2>/dev/null)"; then
  echo "Cluster already exists, reusing it."
else
  kind create cluster --config "$ROOT_DIR/cluster/kind-config.yaml"
fi
kubectl config use-context "kind-$CLUSTER"

step "2/6 Installing Calico $CALICO_VERSION (enforces NetworkPolicies)"
kubectl apply -f "https://raw.githubusercontent.com/projectcalico/calico/$CALICO_VERSION/manifests/calico.yaml"
kubectl -n kube-system rollout status daemonset/calico-node --timeout=300s
kubectl wait --for=condition=Ready nodes --all --timeout=300s

step "3/6 Installing metrics-server $METRICS_SERVER_VERSION (needed by the autoscaler)"
kubectl apply -f "https://github.com/kubernetes-sigs/metrics-server/releases/download/$METRICS_SERVER_VERSION/components.yaml"
# kind uses self-signed kubelet certificates, so skip TLS verification locally.
kubectl -n kube-system patch deployment metrics-server --type=json \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]' || true
kubectl -n kube-system rollout status deployment/metrics-server --timeout=180s

step "4/6 Installing Argo CD $ARGOCD_VERSION"
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/$ARGOCD_VERSION/manifests/install.yaml"
# Track resources with an annotation instead of the app.kubernetes.io/instance
# label. Otherwise Argo CD overwrites the label Helm charts use to connect
# ServiceMonitors to Services, and Prometheus silently loses kube-state-metrics.
kubectl -n argocd patch configmap argocd-cm --type merge \
  -p '{"data":{"application.resourceTrackingMethod":"annotation"}}'
kubectl -n argocd rollout restart statefulset/argocd-application-controller
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout=300s
kubectl -n argocd rollout status deployment/argocd-server --timeout=300s
kubectl -n argocd rollout status deployment/argocd-applicationset-controller --timeout=300s

# CodeSentry tenant: its JWT signing key is generated here and stored only in
# the cluster, never in Git. Argo CD later adopts the namespace.
kubectl create namespace tenant-codesentry --dry-run=client -o yaml | kubectl apply -f -
if ! kubectl -n tenant-codesentry get secret codesentry-jwt >/dev/null 2>&1; then
  kubectl -n tenant-codesentry create secret generic codesentry-jwt \
    --from-literal=security.jwt.secret="$(openssl rand -hex 32)"
fi

step "5/6 Handing control to Git: applying the root app"
kubectl apply -f "$ROOT_DIR/platform/root-app.yaml"

step "6/6 Waiting for tenants to come up (first run pulls images, 3-8 min)"
for t in acme globex initech; do
  until kubectl get ns "tenant-$t" >/dev/null 2>&1; do sleep 5; done
  until kubectl -n "tenant-$t" get deployment podinfo >/dev/null 2>&1; do sleep 5; done
  kubectl -n "tenant-$t" rollout status deployment/podinfo --timeout=600s
done

ARGO_PASS=$(kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d)
cat <<EOF

Platform is up.

  Argo CD   : make argocd   -> https://localhost:8080  (user: admin  password: $ARGO_PASS)
  Grafana   : make grafana  -> http://localhost:3000   (user: admin  password: platform-demo)
  Prometheus: make prometheus -> http://localhost:9090
  A tenant  : make tenant T=acme -> http://localhost:9898

Next: run the isolation test with 'make test-isolation'.
EOF
