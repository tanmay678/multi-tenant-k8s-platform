# Multi-tenant Kubernetes platform

![CI](https://github.com/tanmay678/multi-tenant-k8s-platform/actions/workflows/ci.yaml/badge.svg)

I built this to learn how SaaS companies run many customers on one shared Kubernetes cluster without those customers affecting each other.

There are three fake client companies (Acme, Globex and Initech), each on a different plan. They share one cluster, but each one gets its own namespace, its own CPU and memory limits, and network rules that stop it from talking to the others. Nothing is deployed by hand: I push to this repo and Argo CD makes the cluster match it. Prometheus and Grafana watch each tenant against a 99.5% availability target.

It all runs locally on [kind](https://kind.sigs.k8s.io/) inside an Ubuntu VM, so it costs nothing.

![Argo CD with every app synced and healthy](docs/images/argocd.png)

## What's in it

- **GitOps with Argo CD.** One "root" app points at `platform/apps/`, and an ApplicationSet creates one app per folder in `tenants/overlays/`. Adding a tenant means copying a folder and opening a pull request. If someone changes something with `kubectl`, Argo CD puts it back.
- **Tenant isolation.** Each namespace starts with a deny-all NetworkPolicy (Calico enforces it), then allows only same-namespace traffic, DNS and Prometheus scraping. Every tenant also has a ResourceQuota, a LimitRange, and Pod Security set to `restricted`. An Argo CD AppProject stops tenant apps from deploying outside `tenant-*` namespaces.
- **Plans.** Gold, silver and bronze tenants get different quotas and autoscaling limits from one shared Kustomize base.
- **Reliability.** Autoscaling, PodDisruptionBudgets, rolling updates that never drop below current capacity (`maxUnavailable: 0`), and health probes.
- **Monitoring.** kube-prometheus-stack with my own SLO rules, an error-budget burn-rate alert plus seven other tenant alerts, and a per-tenant Grafana dashboard. The alert rules have unit tests that run in CI with `promtool`.
- **CI.** Every push is linted, every tenant is rendered and checked against Kubernetes schemas, and the output is scanned with Checkov and Trivy.

## How I tested it

Instead of just saying it's isolated and reliable, I broke it on purpose four times and wrote down what happened. The full notes are in [`docs/drills/`](docs/drills/).

| Test | What I did | What happened |
|---|---|---|
| Isolation | Tried to reach each tenant from the others | 4/4 passed: same-tenant traffic allowed, cross-tenant traffic blocked |
| Pod crash | Killed one of Acme's pods | Back up in under 5 seconds with 0 failed requests, because the second pod kept serving |
| Error spike | Made Globex return HTTP 500s | Warning alert after about 3 minutes, critical SLO alert after about 5, and only for Globex |
| Noisy neighbour | Pushed a version of Initech that grabs 300 MB of memory against a 128 Mi limit | It kept getting OOM-killed, the old pod kept serving, and Acme and Globex latency stayed under 5 ms |
| Bad deploy | Pushed an image tag that doesn't exist to all three tenants | No downtime: the broken pods never replaced the working ones. `git revert` fixed everything in under a minute |

![Grafana during the error spike drill](docs/images/drill2-error-spike.png)

![Alertmanager showing the SLO alerts for Globex only](docs/images/drill2-alerts.png)

![All three tenants degraded during the bad deploy, while the old pods kept serving](docs/images/drill4-bad-deploy.png)

## Problems I ran into

These taught me more than the parts that worked first time.

- **Pod metrics were missing from Grafana.** Request rates showed up, but restarts, running pods and quotas were empty. I followed it back from Grafana to Prometheus and found Prometheus had no kube-state-metrics target at all. The ServiceMonitor was looking for the label `app.kubernetes.io/instance=kps`, but Argo CD had overwritten it with `monitoring`, because it uses that same label to track what it manages. I switched Argo CD to annotation-based tracking and added it to `scripts/up.sh`.
- **CI broke on the Trivy step.** The `aquasecurity/trivy-action` tag I used had been removed after the action's tags were hijacked in a supply-chain attack in March 2026. I moved to the release published after the incident. Next step: pin actions to commit SHAs so a moved tag can never change what runs.
- **The dashboard showed "No data" when nothing was failing.** Zero errors meant Prometheus had no error series to divide, so availability came out blank instead of 100%. Fixed with an `or vector(0)` fallback.
- **The error-traffic generator silently didn't start.** It used the same pod names as the normal-traffic generator, so Kubernetes rejected it. I gave the two kinds of traffic different names.

## A real app on the platform: CodeSentry AI

The three demo tenants run a test app. To check the platform works for something real, I added [CodeSentry AI](https://github.com/tanmay678/codesentry-ai), my AI code-review service, as a fourth tenant in `tenants/overlays/codesentry`. It runs a Spring Boot app plus its own private LLM (Ollama), and gets the same guardrails as everyone else: deny-all networking, a quota, limits and Pod Security "restricted". The only extra network rule lets Ollama download its model over HTTPS.

A few things it needed that the demo tenants didn't: persistent volumes (SQLite and the model files), a startup probe for the slow Java start, a PostSync Job that pulls the model, and a JWT secret that `scripts/up.sh` creates in the cluster so it never touches Git. It has its own Grafana dashboard and alerts.

It needs more memory than the demo tenants (about 1.9 GB requested, 3.8 GB limit), so give the VM at least 10 GB of RAM, or scale the demo tenants down while you use it.

## Run it yourself

You need Docker, `kind`, `kubectl` and `make`. I used an Ubuntu 24.04 VM with 4 CPUs and 8 GB of RAM.

Argo CD deploys from GitHub, so fork the repo first and keep it public. If your username isn't `tanmay678`, update the URLs:

```bash
grep -rl tanmay678 platform | xargs sed -i 's/tanmay678/<your-username>/g'
```

Then:

```bash
make up               # cluster, Calico, metrics-server, Argo CD, then everything else from Git (5-10 min)
make status           # every app should be Synced and Healthy
make test-isolation   # proves tenants can't reach each other
```

Open the UIs, each in its own terminal:

```bash
make argocd           # https://localhost:8080  (admin, password printed by make up)
make grafana          # http://localhost:3000   (admin / platform-demo)
make alertmanager     # http://localhost:9093
```

Send some traffic so the graphs have something to show:

```bash
make load T=acme W=4
make load T=globex
make stop-load T=acme
```

`make down` deletes the cluster.

### Adding a tenant

```bash
cp -r tenants/overlays/globex tenants/overlays/umbrella
sed -i 's/globex/umbrella/g; s/Globex/Umbrella/g' tenants/overlays/umbrella/*.yaml
git add . && git commit -m "Onboard tenant umbrella" && git push
```

Argo CD picks up the new folder and creates the namespace with its own limits, network rules and monitoring.

## Repo layout

```
cluster/kind-config.yaml            3-node kind cluster
platform/root-app.yaml              the one thing applied by hand
platform/apps/                      Argo CD project, ApplicationSet, monitoring apps
platform/monitoring-config/         SLO rules, alerts, Grafana dashboard
tenants/base/                       what every tenant gets
tenants/overlays/<tenant>/          per-tenant namespace, plan, quota, scaling
tenants/overlays/codesentry/        the CodeSentry AI app and its LLM
tenants/components/noisy-neighbour  patch used in the noisy-neighbour drill
scripts/                            up, down, isolation test, load, drills
docs/drills/                        drill runbooks and results
tests/alerts-test.yaml              alert rule unit tests
```

## Why I made some choices

- **Kustomize instead of Helm for tenants.** Tenants only differ in a few values, and with overlays every difference is visible in the pull request.
- **No `replicas` in the Deployment.** The autoscaler owns that number. If Git set it too, Argo CD and the autoscaler would keep undoing each other.
- **Two-window burn-rate alert.** Checking a 1-hour and a 5-minute window together fires quickly for real incidents but ignores short blips.
- **Calico on kind.** It enforces NetworkPolicies, so the isolation test is testing something real.

## What I'd do next

- Pin images and GitHub Actions to digests, with Renovate keeping them updated
- Send alerts to Slack or email
- Canary releases with Argo Rollouts, so a bad version only reaches one tenant
- Kyverno policies to block unsigned images
- Run the same setup on EKS (the control plane costs about USD 0.10 an hour, so only for a demo)

## About the app

Each tenant runs [podinfo](https://github.com/stefanprodan/podinfo), a small open-source app made for testing Kubernetes setups. It exposes Prometheus metrics and has endpoints for faking errors, crashes and CPU or memory load, which is what the drills use.
