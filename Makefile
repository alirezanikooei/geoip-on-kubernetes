.PHONY: bootstrap-check bootstrap
bootstrap-check:
	cd ansible && ansible-playbook playbooks/bootstrap-hypervisor.yml --check

bootstrap:
	cd ansible && ansible-playbook playbooks/bootstrap-hypervisor.yml
