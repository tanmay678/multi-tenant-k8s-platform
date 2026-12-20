#!/usr/bin/env bash
# Sends steady traffic to one tenant so dashboards and autoscaling have data.
# Usage: scripts/load.sh <tenant> [path] [workers]
#   scripts/load.sh acme                 # normal traffic
#   scripts/load.sh globex /status/500   # errors (failure drill 2)
#   scripts/load.sh acme / 8             # heavier load to trigger autoscaling
# Stop with: kubectl -n tenant-<tenant> delete pod -l role=loadgen
set -euo pipefail
TENANT=${1:?usage: load.sh <tenant> [path] [workers]}
REQ_PATH=${2:-/}
WORKERS=${3:-2}
NS="tenant-$TENANT"
# Error traffic gets its own pod names so it can run alongside normal traffic.
KIND=$([[ $REQ_PATH == /status/* ]] && echo err || echo ok)

for i in $(seq 1 "$WORKERS"); do
cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: Pod
metadata:
  name: loadgen-$KIND-$i
  namespace: $NS
  labels:
    role: loadgen
spec:
  restartPolicy: Never
  securityContext:
    runAsNonRoot: true
    runAsUser: 65534
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: loadgen
      image: busybox:1.36
      command: ["/bin/sh", "-c", "while true; do wget -q -T 2 -O /dev/null http://podinfo:9898$REQ_PATH || true; done"]
      resources:
        requests: { cpu: 20m, memory: 16Mi }
        limits: { cpu: 100m, memory: 32Mi }
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities:
          drop: ["ALL"]
EOF
done
echo "Started $WORKERS load generator(s) against $NS$REQ_PATH"
echo "Stop: kubectl -n $NS delete pod -l role=loadgen"
