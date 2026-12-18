.PHONY: up down argocd grafana prometheus alertmanager tenant test-isolation load load-errors stop-load drill-crash validate status

up:              ## Create the cluster and hand control to Argo CD
	bash scripts/up.sh

down:            ## Delete the cluster
	bash scripts/down.sh

status:          ## Show Argo CD apps and tenant pods
	kubectl -n argocd get applications
	kubectl get pods -A -l app=podinfo -o wide

argocd:          ## Open Argo CD on https://localhost:8080
	kubectl -n argocd port-forward svc/argocd-server 8080:443

grafana:         ## Open Grafana on http://localhost:3000
	kubectl -n monitoring port-forward svc/kps-grafana 3000:80

prometheus:      ## Open Prometheus on http://localhost:9090
	kubectl -n monitoring port-forward svc/kps-prometheus 9090:9090

alertmanager:    ## Open Alertmanager on http://localhost:9093
	kubectl -n monitoring port-forward svc/kps-alertmanager 9093:9093

tenant:          ## Open a tenant app, e.g. make tenant T=acme
	kubectl -n tenant-$(T) port-forward svc/podinfo 9898:9898

test-isolation:  ## Prove tenants cannot reach each other
	bash scripts/test-isolation.sh

load:            ## Normal traffic, e.g. make load T=acme W=4
	bash scripts/load.sh $(T) / $(or $(W),2)

load-errors:     ## Error traffic for drill 2, e.g. make load-errors T=globex
	bash scripts/load.sh $(T) /status/500 2

stop-load:       ## Stop load generators, e.g. make stop-load T=acme
	kubectl -n tenant-$(T) delete pod -l role=loadgen --ignore-not-found

drill-crash:     ## Drill 1: crash a pod, e.g. make drill-crash T=acme
	bash scripts/drill-pod-crash.sh $(T)

validate:        ## Render and schema-check every tenant (same as CI)
	@for t in tenants/overlays/*; do \
	  echo "--- $$t"; \
	  kubectl kustomize $$t | kubeconform -strict -summary \
	    -schema-location default \
	    -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'; \
	done
