# Drill 1: Pod crash

**Goal:** show that Kubernetes restarts a crashed container automatically and that users of a gold-tier tenant see no downtime.

## Run

```bash
make load T=acme W=2        # keep traffic flowing during the drill
make grafana                # watch the Tenant Overview dashboard, tenant = tenant-acme
make drill-crash T=acme     # crashes one podinfo pod via its /panic endpoint
```

## What should happen

1. The container exits, the kubelet restarts it, and `RESTARTS` goes from 0 to 1.
2. The readiness probe takes the pod out of the Service while it restarts, so traffic goes to the other replica (gold tier runs at least 2).
3. The error ratio panel stays at or near 0.
4. If you crash it 3 times within 10 minutes, `TenantPodCrashLooping` fires in Alertmanager.

## Postmortem (fill in after running)

| Item | Result |
|---|---|
| Date | 20 Dec 2026 |
| Time from crash to pod Ready | under 5 seconds |
| Failed requests during the drill | 0 (availability stayed at 100%) |
| Alert fired? | No: one restart is below the TenantPodCrashLooping threshold (more than 2 in 10 min), as intended |
| What I learned | The liveness probe restarted the crashed container in under 5 s; the readiness probe kept traffic on the second replica, so users saw no errors. Running at least 2 replicas is what makes a single crash invisible. |

**Why it works:** the liveness probe restarts unhealthy containers, the readiness probe stops traffic to them, and having more than one replica means another pod keeps serving.
