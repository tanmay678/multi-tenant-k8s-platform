#!/usr/bin/env bash
# Proves tenant isolation with NetworkPolicies:
#   acme -> acme   should be ALLOWED (same namespace)
#   acme -> globex should be BLOCKED (default-deny between tenants)
set -uo pipefail

# Starts a short-lived pod in <from_ns> that tries to reach <url>.
# Returns 0 if the request succeeded, 1 if it was blocked or timed out.
probe() {
  local from_ns=$1 url=$2 name="probe-$RANDOM"
  cat <<EOF | kubectl apply -f - >/dev/null
apiVersion: v1
kind: Pod
metadata:
  name: $name
  namespace: $from_ns
  labels:
    role: probe
spec:
  restartPolicy: Never
  securityContext:
    runAsNonRoot: true
    runAsUser: 65534
    seccompProfile:
      type: RuntimeDefault
  containers:
    - name: probe
      image: busybox:1.36
      command: ["wget", "-q", "-T", "4", "-O", "/dev/null", "$url"]
      securityContext:
        allowPrivilegeEscalation: false
        readOnlyRootFilesystem: true
        capabilities:
          drop: ["ALL"]
EOF
  local phase=""
  for _ in $(seq 1 30); do
    phase=$(kubectl -n "$from_ns" get pod "$name" -o jsonpath='{.status.phase}' 2>/dev/null)
    [[ $phase == Succeeded || $phase == Failed ]] && break
    sleep 1
  done
  kubectl -n "$from_ns" delete pod "$name" --wait=false >/dev/null 2>&1
  [[ $phase == Succeeded ]]
}

pass=0; fail=0
check() {
  local desc=$1 expected=$2 from_ns=$3 url=$4 got
  if probe "$from_ns" "$url"; then got=allowed; else got=blocked; fi
  if [[ $got == "$expected" ]]; then
    printf "  \033[32mPASS\033[0m  %-40s %s\n" "$desc" "$got"; pass=$((pass+1))
  else
    printf "  \033[31mFAIL\033[0m  %-40s expected %s, got %s\n" "$desc" "$expected" "$got"; fail=$((fail+1))
  fi
}

echo "Tenant isolation test"
check "acme    -> acme    (same tenant)"  allowed tenant-acme    http://podinfo.tenant-acme:9898/healthz
check "acme    -> globex  (other tenant)" blocked tenant-acme    http://podinfo.tenant-globex:9898/healthz
check "globex  -> initech (other tenant)" blocked tenant-globex  http://podinfo.tenant-initech:9898/healthz
check "initech -> acme    (other tenant)" blocked tenant-initech http://podinfo.tenant-acme:9898/healthz

echo "Result: $pass passed, $fail failed"
[[ $fail -eq 0 ]]
