export SRE_ENV ?= lab
TF = terraform -chdir=terraform/environments/$(SRE_ENV)

.PHONY: check-config
check-config:
	python3 scripts/check-environment.py

.PHONY: bootstrap-check bootstrap
bootstrap-check: check-config
	cd ansible && ansible-playbook playbooks/bootstrap-hypervisor.yml --check

bootstrap: check-config
	cd ansible && ansible-playbook playbooks/bootstrap-hypervisor.yml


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
