# Multi-Tenant Kubernetes Platform with GitOps

A production-style Kubernetes platform that hosts several client companies ("tenants") on one shared cluster, keeps them isolated from each other, deploys every change from Git with Argo CD, and watches each tenant against a 99.5% availability target.

It runs entirely on a laptop with [kind](https://kind.sigs.k8s.io/), so it costs nothing to run.

![CI](https://github.com/tanmay678/multi-tenant-k8s-platform/actions/workflows/ci.yaml/badge.svg)

## What it shows

| Area | What is built |
|---|---|
| **GitOps** | Argo CD "app of apps". One `ApplicationSet` creates an app for every folder in `tenants/overlays/`, so onboarding a tenant is a pull request. Self-heal reverts any manual change made with `kubectl`. |
| **Tenant isolation** | A namespace per tenant with default-deny NetworkPolicies (enforced by Calico), ResourceQuotas, LimitRanges and Pod Security Admission set to `restricted`. An Argo CD `AppProject` stops tenant apps from deploying anywhere except `tenant-*` namespaces. |
| **Tiers** | Gold, silver and bronze tenants get different quotas and autoscaling limits, all from one Kustomize base. |
| **Reliability** | Horizontal Pod Autoscaler, PodDisruptionBudgets, zero-downtime rolling updates (`maxUnavailable: 0`), liveness and readiness probes, pods spread across nodes. |
| **Observability** | Prometheus, Grafana and Alertmanager (kube-prometheus-stack). SLO recording rules, a multi-window error-budget burn alert and seven more tenant alerts. Alert rules are unit-tested with `promtool` in CI. A Grafana dashboard with availability, traffic, errors, p95 latency, scaling, and CPU and memory against quota for each tenant. |
| **Security** | Containers run as non-root with a read-only filesystem and all Linux capabilities dropped. CI runs Checkov and Trivy on the rendered manifests; Checkov passes all 268 checks it runs. |
| **Failure drills** | Scripts and runbooks for a pod crash, an error spike, a noisy neighbour and a bad deploy, each with a postmortem. |

## Architecture

```mermaid
flowchart LR
    dev[Engineer] -->|pull request| gh[GitHub repo]
    gh -->|CI: lint, schema check, Trivy, Checkov| ci[GitHub Actions]
    gh -->|watches main| argo[Argo CD]

    subgraph cluster[kind cluster: 1 control plane + 2 workers, Calico CNI]
        argo --> appset[ApplicationSet: tenants]
        argo --> mon[kube-prometheus-stack]
        appset --> a[tenant-acme<br/>gold]
        appset --> g[tenant-globex<br/>silver]
        appset --> i[tenant-initech<br/>bronze]
        mon -->|scrapes /metrics| a
        mon -->|scrapes /metrics| g
        mon -->|scrapes /metrics| i
        a -. blocked by NetworkPolicy .- g
        g -. blocked by NetworkPolicy .- i
    end

    mon --> graf[Grafana dashboard]
    mon --> am[Alertmanager]
```

Each tenant namespace contains the same building blocks:

```
tenant-<name>/
├── Deployment (podinfo, hardened)      ├── ResourceQuota + LimitRange
├── Service                             ├── 4 NetworkPolicies (default deny)
├── HorizontalPodAutoscaler             ├── ServiceMonitor (metrics)
└── PodDisruptionBudget                 └── Namespace with Pod Security "restricted"
```

## Repository layout

```
cluster/kind-config.yaml            local 3-node cluster definition
platform/root-app.yaml              the only manifest applied by hand
platform/apps/                      Argo CD project, ApplicationSet, monitoring apps
platform/monitoring-config/         SLO rules, alerts, Grafana dashboard
tenants/base/                       everything a tenant gets
tenants/overlays/<tenant>/          per-tenant namespace, tier, quota, scaling
tenants/components/noisy-neighbour  optional patch used in failure drill 3
scripts/                            up, down, isolation test, load, drills
docs/                               drills, postmortems, concepts explained
.github/workflows/ci.yaml           CI pipeline
tests/alerts-test.yaml              unit tests for the alert rules
```

## Prerequisites

- A laptop with **16 GB RAM** recommended (8 GB works if you close other apps).
- **Windows:** WSL2 with Ubuntu, plus Docker Desktop with WSL integration turned on. **Mac or Linux:** Docker.
- `kind`, `kubectl` and `make`. On Ubuntu or WSL2:

```bash
sudo apt-get update && sudo apt-get install -y make curl
# kubectl
curl -LO "https://dl.k8s.io/release/$(curl -Ls https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
sudo install kubectl /usr/local/bin/ && rm kubectl
# kind
curl -Lo kind https://kind.sigs.k8s.io/dl/v0.25.0/kind-linux-amd64
sudo install kind /usr/local/bin/ && rm kind
```

## Run it

> Argo CD deploys from **your** GitHub copy of this repo, so push it to GitHub first and keep the repo public. If your GitHub username is not `tanmay678`, run `grep -rl tanmay678 platform | xargs sed -i 's/tanmay678/<your-username>/g'` and push.

```bash
make up                 # cluster + Calico + metrics-server + Argo CD + everything from Git (5-10 min)
make status             # all Argo CD apps should be Synced and Healthy
make test-isolation     # proves tenants cannot reach each other
```

Open the tools (each command keeps running; use a new terminal for each):

```bash
make argocd             # https://localhost:8080   user admin, password printed by make up
make grafana            # http://localhost:3000    user admin, password platform-demo
make tenant T=acme      # http://localhost:9898    the tenant's app
```

In Grafana, open **Dashboards → Multi-Tenant Platform – Tenant Overview**. Start some traffic so the graphs move:

```bash
make load T=acme W=4    # traffic for acme (4 workers)
make load T=globex      # traffic for globex
make stop-load T=acme   # stop it
```

When you're done: `make down` deletes everything.

## Failure drills

| # | Drill | How | What to observe |
|---|---|---|---|
| 1 | Pod crash | `make drill-crash T=acme` | Restart count goes up, pod is ready again in seconds, other replica keeps serving |
| 2 | Error spike | `make load-errors T=globex` | Error ratio panel jumps, `TenantHighErrorRate` then `TenantErrorBudgetFastBurn` fire |
| 3 | Noisy neighbour | Enable the component in `tenants/overlays/initech/kustomization.yaml` and push | Initech is CPU-throttled and OOM-killed inside its limits; Acme and Globex latency stays flat |
| 4 | Bad deploy | Change the image tag to one that doesn't exist and push | New pod fails to pull, old pods keep serving (`maxUnavailable: 0`), fix with `git revert` |

Runbooks and postmortems are in [`docs/drills/`](docs/drills/).

## Onboard a new tenant

```bash
cp -r tenants/overlays/globex tenants/overlays/umbrella
sed -i 's/globex/umbrella/g; s/Globex/Umbrella/g' tenants/overlays/umbrella/*.yaml
git add . && git commit -m "Onboard tenant umbrella" && git push
```

Argo CD notices the new folder and creates `tenant-umbrella` with its own isolation, quota, monitoring and alerts. Nothing is run by hand.

## Design decisions

- **Kustomize, not Helm, for tenants.** Tenants differ only in a few values, so one base plus small overlays keeps every difference visible in a pull request.
- **No `replicas` in the Deployment.** The autoscaler owns the replica count; putting it in Git would make Argo CD and the autoscaler undo each other's changes.
- **Default-deny networking.** Each tenant starts with no network access, and only same-namespace traffic, DNS and Prometheus scraping are allowed back.
- **Multi-window burn-rate alert.** Alerting on a 1-hour and a 5-minute window together catches real incidents fast without paging on short blips.
- **kind with Calico.** It runs free on a laptop, and Calico enforces NetworkPolicies, so the isolation is actually tested.

## Moving to AWS (EKS)

The same Git repo works on Amazon EKS: create the cluster (for example with the `terraform-aws-modules/eks` module), install Argo CD and apply `platform/root-app.yaml`. On EKS, the VPC CNI's network policy support replaces Calico. **Cost warning:** an EKS control plane costs about USD 0.10 per hour even when idle, so create it for a demo and delete it the same day.

## Next improvements

- Pin images by digest and let Renovate keep them up to date
- Send Alertmanager notifications to Slack or email
- Add Kyverno policies that block unsigned images and missing labels
- Per-tenant Grafana access with folders and teams

## Screenshots

Add yours to `docs/images/` after running the platform:
- Argo CD with all apps Synced and Healthy
- Grafana tenant dashboard during a drill
- `make test-isolation` output

## What the app is

Each tenant runs [podinfo](https://github.com/stefanprodan/podinfo), a small open-source web app made for testing Kubernetes platforms. It exposes Prometheus metrics and has built-in endpoints to simulate errors, delays, crashes and CPU or memory stress, which is what the drills use.

## License

MIT
