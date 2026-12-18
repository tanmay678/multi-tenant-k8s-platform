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
| Date | |
| Time from crash to pod Ready | ___ seconds |
| Failed requests during the drill | ___ |
| Alert fired? | yes / no, which one |
| What I learned | |

**Why it works:** the liveness probe restarts unhealthy containers, the readiness probe stops traffic to them, and having more than one replica means another pod keeps serving.
