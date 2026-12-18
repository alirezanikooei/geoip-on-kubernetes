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
	$(TF) show -json review.tfplan | python3 -c 'import json,sys; changes=json.load(sys.stdin).get("resource_changes",[]); sys.exit("Existing VM updates require separate review. Use make storage-attach for data disks.") if any(c["type"]=="libvirt_domain" and c["change"]["actions"] not in (["create"],["no-op"]) for c in changes) else None'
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

.PHONY: cache-storage storage-check storage-disks storage-attach storage verify-storage
cache-storage:
	python3 scripts/cache-storage.py

storage-check: check-config cache-storage
	cd ansible && ansible-playbook playbooks/storage-disks.yml --check
	cd ansible && ansible-playbook playbooks/storage-attach.yml --check
	$(TF) validate

storage-disks: check-config
	cd ansible && ansible-playbook playbooks/storage-disks.yml

storage-attach: storage-disks
	cd ansible && ansible-playbook playbooks/storage-attach.yml
	$(TF) plan -input=false -detailed-exitcode

storage: check-config cache-storage
	$(K8S) playbooks/storage-guests.yml
	$(K8S) playbooks/storage-driver.yml

verify-storage: check-config
	$(K8S) playbooks/verify-storage.yml
