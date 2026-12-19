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

.PHONY: cache-storage storage-check storage verify-storage
cache-storage:
	python3 scripts/cache-storage.py

storage-check: check-config cache-storage
	cd ansible && ansible-playbook playbooks/storage-disks.yml --check
	$(TF) validate
	$(TF) plan -input=false -detailed-exitcode

storage: storage-check
	$(K8S) playbooks/storage-guests.yml
	$(K8S) playbooks/storage-driver.yml

verify-storage: check-config
	$(K8S) playbooks/verify-storage.yml

.PHONY: cache-monitoring monitoring-check monitoring verify-monitoring
cache-monitoring:
	python3 scripts/cache-monitoring.py

monitoring-check: check-config cache-monitoring
	$(K8S) playbooks/monitoring.yml --syntax-check
	$(K8S) playbooks/verify-monitoring.yml --syntax-check

monitoring: monitoring-check
	$(K8S) playbooks/monitoring.yml

verify-monitoring: check-config
	$(K8S) playbooks/verify-monitoring.yml
