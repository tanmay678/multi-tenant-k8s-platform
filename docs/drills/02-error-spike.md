# Drill 2: Error spike and SLO burn

**Goal:** show that the alerting catches a tenant returning errors, and explain the error-budget alert.

## Run

```bash
make load T=globex            # normal traffic first, wait 5 minutes
make load-errors T=globex     # add traffic that returns HTTP 500
make alertmanager             # http://localhost:9093
```

Stop it afterwards with `make stop-load T=globex`.

## What should happen

1. The **Error ratio by tenant** panel for `tenant-globex` rises far above the 0.5% budget line.
2. After about 2 minutes, `TenantHighErrorRate` (warning) fires.
3. Once the 1-hour error ratio also passes 7.2%, `TenantErrorBudgetFastBurn` (critical) fires. That's the alert that would page an on-call engineer.
4. Acme and Initech are unaffected.

## The maths, in plain words

- SLO: 99.5% of requests succeed, so the error budget is 0.5%.
- A burn rate of 14.4 means using the budget 14.4 times faster than allowed. At that speed a 30-day budget is gone in about 2 days.
- 14.4 × 0.5% = 7.2%, which is the alert threshold.
- Requiring both the 1-hour and the 5-minute window to be above 7.2% means the alert fires fast for a real incident but doesn't fire for a 30-second blip.

## Postmortem (fill in after running)

| Item | Result |
|---|---|
| Time from first error to `TenantHighErrorRate` | about 3 min (17:46:36 IST) |
| Time to `TenantErrorBudgetFastBurn` | about 5 min (17:48:36 IST) |
| Peak error ratio | 100% (lowest 1h availability: 91.6%) |
| Other tenants affected? | No. Acme and Initech stayed at 0% errors and raised no alerts |
| What I'd change | Route the critical alert to email or Slack through Alertmanager. Also seen: CPUThrottlingHigh on the load generators, which shows container CPU limits being enforced |
