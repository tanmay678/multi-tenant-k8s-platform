# Drill 4: Bad deploy and rollback

**Goal:** show that a broken release doesn't take a tenant down, and that rollback is a Git operation.

## Run

1. Start traffic: `make load T=globex`
2. In `tenants/base/deployment.yaml`, change the image tag to one that doesn't exist:
   ```yaml
   image: ghcr.io/stefanprodan/podinfo:9.9.9-broken
   ```
3. Commit and push: `git commit -am "Drill 4: bad release" && git push`

## What should happen

- Argo CD syncs the change to **all three tenants**, since they share the base.
- Each Deployment starts one new pod, which fails with `ImagePullBackOff`.
- Because `maxUnavailable: 0`, Kubernetes doesn't remove any old pod until a new one is ready, so **the old version keeps serving** and the error ratio stays at 0.
- After the 2-minute progress deadline, the rollout is marked failed: `TenantRolloutStuck` fires and Argo CD shows the apps as **Degraded**.

```bash
kubectl -n tenant-globex get pods -l app=podinfo
kubectl -n tenant-globex describe pod <new-pod> | tail -5
```

## Roll back

```bash
git revert HEAD && git push
```

Argo CD syncs the revert and the broken pods disappear. Don't use `kubectl rollout undo`: Argo CD's self-heal would put the broken version back, because Git is the source of truth.

## Postmortem (fill in after running)

| Item | Result |
|---|---|
| Failed requests during the bad release | None. Error ratio stayed at 0%; every old pod kept serving because maxUnavailable: 0 never removed them |
| Time to detect (alert) | About 4-5 min: up to 3 min for Argo CD to sync, plus the 2-minute progress deadline. All 3 tenant apps went Degraded and TenantRolloutStuck fired. |
| Time to roll back after `git push` | Under 1 min (git revert pushed at 18:50:09; broken pods already gone when checked) |
| How would a canary release have helped? | A canary (for example Argo Rollouts) would send the new version to one tenant or a small share of traffic first and stop automatically on failure, instead of rolling it out to all three tenants at once. |
