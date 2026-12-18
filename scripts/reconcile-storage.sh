#!/usr/bin/env bash
# One-time migration for existing domains with out-of-band hot-plugged disks.
set -euo pipefail
export SRE_ENV=${SRE_ENV:-lab}
tf=(terraform "-chdir=terraform/environments/$SRE_ENV")
make storage-check
# Recheck both definitions and complete any missing attachments.
(cd ansible && ansible-playbook playbooks/storage-attach.yml)
make verify-kubernetes
nodes=$("${tf[@]}" output -json nodes | python3 -c 'import json,sys; print(*sorted(json.load(sys.stdin)), sep="\n")')
for node in $nodes; do
    echo "Review $node only. Expect an in-place disk list update. Cancel any other change."
    "${tf[@]}" apply "-target=module.cluster.libvirt_domain.node[\"$node\"]"
    make verify-kubernetes
done
"${tf[@]}" plan -detailed-exitcode
