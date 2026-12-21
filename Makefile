export SRE_ENV ?= lab
TF = terraform -chdir=terraform/environments/$(SRE_ENV)

.PHONY: check-config
check-config:
	python3 scripts/check-environment.py

.PHONY: bootstrap-check bootstrap
bootstrap-check: check-config
	cd ansible && ansible-playbook playbooks/bootstrap-hypervisor.yml --check
	cd ansible && ansible-playbook playbooks/storage-disks.yml --check

bootstrap: check-config
	cd ansible && ansible-playbook playbooks/bootstrap-hypervisor.yml
	cd ansible && ansible-playbook playbooks/storage-disks.yml


.PHONY: guest-check guests init plan provision
guest-check: check-config
	cd ansible && ansible-playbook playbooks/prepare-guests.yml --check

guests: check-config
	cd ansible && ansible-playbook playbooks/prepare-guests.yml

init: check-config
	$(TF) init -input=false
	$(TF) validate

plan: init
	$(TF) plan -input=false -out=review.tfplan

provision: check-config
	$(TF) show -json review.tfplan | python3 -c 'import json,sys; actions=[r["change"]["actions"] for r in json.load(sys.stdin).get("resource_changes",[]) if r["type"]=="libvirt_domain"]; sys.exit("Refusing VM deletion or multiple control-plane updates in one apply.") if any("delete" in a for a in actions) or actions.count(["update"]) > 1 else None'
	cd ansible && ansible-playbook playbooks/prepare-guests.yml --check -e require_prepared=true
	$(TF) apply -input=false review.tfplan

.PHONY: verify
verify: check-config
	cd ansible && ansible-playbook -i ../scripts/guest-inventory.py playbooks/verify-guests.yml

K8S = cd ansible && ANSIBLE_INVENTORY_ANY_UNPARSED_IS_FAILED=true ansible-playbook -i ../scripts/guest-inventory.py
.PHONY: kubernetes-check kubernetes verify-kubernetes
kubernetes-check: check-config
	$(K8S) playbooks/kubernetes.yml --check

kubernetes: check-config
	$(K8S) playbooks/kubernetes.yml

verify-kubernetes: check-config
	$(K8S) playbooks/verify-kubernetes.yml

export RKE2_SOURCE ?= internet
.PHONY: cache-rke2 root-kubectl-check root-kubectl
cache-rke2: check-config
	python3 scripts/cache-rke2.py

root-kubectl-check: check-config
	$(K8S) playbooks/root-kubectl.yml --check

root-kubectl: check-config
	$(K8S) playbooks/root-kubectl.yml

.PHONY: storage-check storage storage-driver verify-storage
storage-check: check-config
	cd ansible && ansible-playbook playbooks/storage-disks.yml --check
	$(TF) validate
	$(TF) plan -input=false -detailed-exitcode

storage: storage-check
	$(K8S) playbooks/storage-guests.yml
	$(MAKE) storage-driver

storage-driver: check-config
	$(K8S) playbooks/storage-driver.yml

verify-storage: check-config
	$(K8S) playbooks/verify-storage.yml

.PHONY: monitoring-check monitoring verify-monitoring
monitoring-check: check-config
	$(K8S) playbooks/monitoring.yml --syntax-check
	$(K8S) playbooks/verify-monitoring.yml --syntax-check

monitoring: monitoring-check
	$(K8S) playbooks/monitoring.yml

verify-monitoring: check-config
	$(K8S) playbooks/verify-monitoring.yml

.PHONY: alerting-check alerting test-alerting test-alerting-email
alerting-check: check-config
	$(K8S) playbooks/alerting.yml --syntax-check
	$(K8S) playbooks/test-alerting.yml --syntax-check
	$(K8S) playbooks/test-alerting-email.yml --syntax-check

alerting: alerting-check
	$(K8S) playbooks/alerting.yml

test-alerting: alerting-check
	$(K8S) playbooks/test-alerting.yml

test-alerting-email: alerting-check
	$(K8S) playbooks/test-alerting-email.yml

.PHONY: test-rules
test-rules:
	PATH="$(CURDIR)/.cache/bin:$$PATH" python3 scripts/test-rules.py

.PHONY: postgres-check postgres verify-postgres
postgres-check: check-config
	$(K8S) playbooks/postgres.yml --syntax-check
	$(K8S) playbooks/verify-postgres.yml --syntax-check

postgres: postgres-check
	$(K8S) playbooks/postgres.yml
	$(MAKE) verify-postgres

verify-postgres: check-config
	$(K8S) playbooks/verify-postgres.yml

GEOIP_HELM ?= $(shell PATH="$(CURDIR)/.cache/bin:$$PATH" command -v helm)
export GEOIP_HELM
.PHONY: geoip-check geoip-bootstrap geoip verify-geoip
geoip-check: check-config
	test -x "$(GEOIP_HELM)"
	"$(GEOIP_HELM)" lint --strict kubernetes/geoip
	"$(GEOIP_HELM)" template geoip-api kubernetes/geoip -n geoip --set externalAPI=true >/dev/null
	$(K8S) playbooks/geoip-bootstrap.yml --syntax-check
	$(K8S) playbooks/verify-geoip.yml --syntax-check

geoip-bootstrap: geoip-check
	$(K8S) playbooks/geoip-bootstrap.yml

geoip: flux

verify-geoip: check-config
	$(K8S) playbooks/verify-geoip.yml

.PHONY: flux-check flux verify-flux
flux-check: geoip-check
	python3 scripts/render-flux.py
	python3 scripts/check-flux.py
	$(K8S) playbooks/flux.yml --syntax-check
	$(K8S) playbooks/verify-flux.yml --syntax-check

flux: flux-check
	@test -z "$$(git status --porcelain -- kubernetes gitops ansible scripts Makefile)" || { echo "Commit deployment changes first"; exit 1; }
	@test "$$(git rev-parse HEAD)" = "$$(git ls-remote https://github.com/alirezanikooei/geoip-on-kubernetes.git refs/heads/main | cut -f1)" || { echo "Local HEAD must match public main"; exit 1; }
	$(K8S) playbooks/geoip-bootstrap.yml
	$(K8S) playbooks/flux.yml
	$(MAKE) verify-flux

verify-flux: check-config
	$(K8S) playbooks/verify-flux.yml
	$(MAKE) verify-geoip

.PHONY: edge-check edge verify-edge
edge-check: check-config
	python3 scripts/prepare-edge.py
	.cache/bin/flux build kustomization lab-edge --dry-run --path gitops/edge/lab --kustomization-file kubernetes/edge/sync.yaml >/dev/null
	$(K8S) playbooks/edge.yml --syntax-check
	$(K8S) playbooks/verify-edge.yml --syntax-check

edge: edge-check
	@test -z "$$(git status --porcelain -- gitops/edge)" && test "$$(git rev-parse HEAD)" = "$$(git ls-remote origin refs/heads/main | cut -f1)" || { echo "Commit and push the route to main first"; exit 1; }
	$(K8S) playbooks/edge.yml
	$(MAKE) verify-edge

verify-edge: check-config
	mkdir -p .cache/edge
	$(K8S) playbooks/verify-edge.yml
