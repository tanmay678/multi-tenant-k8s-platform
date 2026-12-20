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
| Acme p95 before / during | 4.75 ms / 4.75 ms (unchanged) |
| Globex p95 before / during | 4.75 ms / 4.75 ms (unchanged) |
| Initech CPU used vs limit | New pod OOMKilled at start (300 MB against a 128 Mi limit) and went into CrashLoopBackOff after 6 restarts in 5 min. The old pod kept serving because maxUnavailable: 0 never removed it, and the rollout stopped at its 2-minute progress deadline. |
| Alerts fired | TenantContainerOOMKilled, TenantPodCrashLooping, TenantRolloutStuck (tenant-initech only) |
| What would have happened without quotas and limits? | The pod could have used memory and CPU until the node was under pressure, slowing or evicting Acme and Globex pods on the same node. Limits kept the damage inside Initech. |
