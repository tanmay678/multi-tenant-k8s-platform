# Drill 3: Noisy neighbour

**Goal:** show that one misbehaving tenant cannot slow down the others on the same nodes.

## Run (GitOps style: the change goes through Git)

1. Start traffic for the well-behaved tenants and note their p95 latency in Grafana:
   ```bash
   make load T=acme
   make load T=globex
   ```
2. In `tenants/overlays/initech/kustomization.yaml`, uncomment:
   ```yaml
   components:
     - ../../components/noisy-neighbour
   ```
3. Commit and push:
   ```bash
   git commit -am "Drill 3: make initech a noisy neighbour" && git push
   ```
4. Argo CD syncs within about 3 minutes (or click **Refresh** in the UI).

## What should happen

- Initech's podinfo tries to burn a full CPU core, but its container limit is 250m, so it is **throttled** at that level.
- It also tries to hold 300 MB in memory against a 128 Mi limit, so it is **OOM-killed** and restarted. `TenantContainerOOMKilled` and later `TenantPodCrashLooping` fire.
- **Acme and Globex latency stays flat**, because quotas and limits keep Initech inside its own allowance.

## Roll back

```bash
git revert HEAD && git push
```

## Postmortem (fill in after running)

| Item | Result |
|---|---|
| Acme p95 before / during | ___ ms / ___ ms |
| Globex p95 before / during | ___ ms / ___ ms |
| Initech CPU used vs limit | |
| Alerts fired | |
| What would have happened without quotas and limits? | |
