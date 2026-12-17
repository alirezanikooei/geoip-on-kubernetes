.PHONY: bootstrap-check bootstrap
bootstrap-check:
	cd ansible && ansible-playbook playbooks/bootstrap-hypervisor.yml --check

bootstrap:
	cd ansible && ansible-playbook playbooks/bootstrap-hypervisor.yml

TF = terraform -chdir=terraform/environments/lab
export TF_VAR_libvirt_uri ?= qemu+sshcmd://bazinga/system

.PHONY: guest-check guests init plan provision
guest-check:
	cd ansible && ansible-playbook playbooks/prepare-guests.yml --check

guests:
	cd ansible && ansible-playbook playbooks/prepare-guests.yml

init:
	$(TF) init -input=false
	$(TF) validate

plan: init
	$(TF) plan -input=false -out=lab.tfplan

provision:
	cd ansible && ansible-playbook playbooks/prepare-guests.yml --check -e require_prepared=true
	$(TF) apply -input=false lab.tfplan

.PHONY: verify
verify:
	cd ansible && ansible-playbook -i ../scripts/guest-inventory.py playbooks/verify-guests.yml
