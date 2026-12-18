# Understand this project (read before any interview)

You must be able to explain every part of this repo in your own words. This page explains each piece simply, then lists the questions interviewers ask.

## The big picture in one paragraph

A company sells software to several client companies. Instead of one cluster per client (expensive), all clients share one Kubernetes cluster. Each client gets its own **namespace**, and the platform makes sure clients can't see each other's traffic, can't use more than their share of CPU and memory, and are monitored separately. Nobody runs `kubectl apply` by hand: every change is a Git commit, and **Argo CD** makes the cluster match Git.

## Each piece, in simple words

| Piece | What it is | Why it's here |
|---|---|---|
| **kind** | Runs a Kubernetes cluster inside Docker containers on your laptop | Free practice cluster with 3 nodes |
| **Calico** | The network plugin for the cluster | kind's default network plugin is replaced so NetworkPolicies are enforced |
| **Namespace** | A folder inside the cluster | One per tenant |
| **Kustomize** | Builds YAML from a shared base plus small per-tenant changes | No copy-pasting the same YAML three times |
| **Argo CD** | Watches Git and applies changes to the cluster | GitOps: Git is the single source of truth |
| **App of apps** | One Argo CD app (`root-app.yaml`) that creates all the other apps | Only one manual step |
| **ApplicationSet** | Creates one Argo CD app per folder in `tenants/overlays/` | New tenant = new folder |
| **AppProject** | Rules for what an Argo CD app may deploy and where | Tenant apps can only touch `tenant-*` namespaces |
| **Self-heal** | Argo CD undoes manual changes | Stops "it works on the cluster but not in Git" |
| **NetworkPolicy** | Firewall rules between pods | Default deny, then allow only what's needed |
| **ResourceQuota** | Total CPU, memory and pods a namespace may use | One tenant can't use the whole cluster |
| **LimitRange** | Default and maximum size for each container | Pods without settings still get limits |
| **Pod Security Admission** | Rejects unsafe pods (root user, privilege escalation) | `restricted` level on every tenant namespace |
| **HPA** | Adds or removes pods based on CPU use | Handles traffic spikes |
| **PodDisruptionBudget** | Keeps at least 1 pod running during maintenance | Safe node drains |
| **Probes** | Readiness: "can I take traffic?" Liveness: "am I stuck? restart me" | Automatic recovery |
| **metrics-server** | Reports pod CPU and memory | The HPA needs it |
| **Prometheus** | Collects metrics every 15 seconds and evaluates alert rules | Monitoring |
| **ServiceMonitor** | Tells Prometheus which apps to scrape | Each tenant is scraped automatically |
| **Grafana** | Dashboards on top of Prometheus | The tenant overview dashboard |
| **Alertmanager** | Groups and routes alerts | Where alerts appear |
| **SLO** | A reliability target: 99.5% of requests succeed | Defines "good enough" |
| **Error budget** | The 0.5% of requests allowed to fail | When it's being used up fast, page someone |
| **Checkov / Trivy** | Scan YAML for security mistakes | Runs in CI on every pull request |
| **kubeconform** | Checks YAML against Kubernetes schemas | Catches typos before deploy |

## How a change flows

1. You edit YAML on a branch and open a pull request.
2. GitHub Actions lints it, builds every tenant with Kustomize, validates the schemas and runs the security scans.
3. You merge to `main`.
4. Argo CD sees the new commit (it checks every 3 minutes) and syncs the cluster.
5. Prometheus and Grafana show the effect; alerts fire if something breaks.
6. To undo, `git revert` and push.

## Commands you should know by heart

```bash
kubectl get pods -n tenant-acme -o wide          # which node each pod is on
kubectl describe pod <pod> -n tenant-acme        # why a pod is not starting
kubectl logs <pod> -n tenant-acme --previous     # logs of the crashed container
kubectl top pods -n tenant-acme                  # CPU and memory (needs metrics-server)
kubectl get resourcequota -n tenant-acme         # quota used vs hard limit
kubectl get networkpolicy -n tenant-acme
kubectl get hpa -n tenant-acme
kubectl kustomize tenants/overlays/acme          # see the final YAML for a tenant
kubectl -n argocd get applications               # Argo CD status
```

## Interview questions you should be ready for

1. **Walk me through your project.** Use the one-paragraph summary above, then the change flow.
2. **What is GitOps and why use it?** Git is the source of truth; changes are reviewed, audited and easy to roll back; the cluster heals itself back to what Git says.
3. **How do you isolate tenants?** Namespaces, default-deny NetworkPolicies, quotas and limit ranges, Pod Security `restricted`, and an Argo CD AppProject limiting where tenant apps deploy.
4. **Why Calico in kind?** kind's default network plugin in older versions didn't enforce NetworkPolicies; Calico does, so the isolation test is real.
5. **Why no `replicas` field in the Deployment?** The HPA owns the replica count. If Git also set it, Argo CD would keep resetting what the HPA scaled to.
6. **What happens if someone runs `kubectl edit` on a tenant?** Self-heal reverts it within minutes.
7. **Explain your SLO alert.** 99.5% target, 0.5% budget, burn rate 14.4 means 7.2% errors; checked on 1-hour and 5-minute windows so it fires fast without paging on short blips.
8. **Requests vs limits?** Requests are what the scheduler reserves; limits are the maximum. Going over the CPU limit means throttling; going over the memory limit means the container is OOM-killed.
9. **Readiness vs liveness probe?** Readiness removes a pod from the Service; liveness restarts it.
10. **How would you run this on AWS?** EKS created with Terraform, the VPC CNI's network policy support instead of Calico, the same Git repo and Argo CD. Mention the control plane cost and deleting it after demos.
11. **What would you improve?** Image digests with Renovate, Kyverno policies, Slack alerts, canary releases with Argo Rollouts.
12. **What was the hardest problem?** Answer honestly with something that actually went wrong for you while running it, and how you found the cause.

## Learn the fundamentals behind it

- Kubernetes basics: the official tutorial at kubernetes.io/docs/tutorials
- Argo CD: the "Getting Started" guide at argo-cd.readthedocs.io
- SLOs and error budgets: the free Google SRE Workbook, chapter "Alerting on SLOs"
