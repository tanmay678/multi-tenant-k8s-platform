#!/usr/bin/env bash
# FAILURE DRILL 1: crash a tenant's pod on purpose and watch Kubernetes heal it.
# Usage: scripts/drill-pod-crash.sh [tenant]   (default: acme)
set -euo pipefail
NS="tenant-${1:-acme}"
POD=$(kubectl -n "$NS" get pod -l app=podinfo -o jsonpath='{.items[0].metadata.name}')

echo "Before:"; kubectl -n "$NS" get pods -l app=podinfo
echo; echo "Crashing $POD with podinfo's /panic endpoint at $(date +%T)..."
kubectl -n "$NS" exec "$POD" -- wget -q -T 2 -O- http://localhost:9898/panic >/dev/null 2>&1 || true

echo "Watching recovery for 40 seconds (RESTARTS should go up, READY back to 1/1):"
for _ in $(seq 1 8); do sleep 5; kubectl -n "$NS" get pod "$POD" --no-headers; done
echo; echo "Record the time to recover in docs/drills/01-pod-crash.md"
