#!/usr/bin/env bash
set -euo pipefail

uri=${1:?Pass a virsh URI such as qemu+ssh://my-hypervisor/system}
inspect() {
    virsh --readonly --connect "$uri" "$@"
}

inspect pool-list --all --details
pools=$(inspect pool-list --all --name)
while IFS= read -r pool; do
    [[ -n "$pool" ]] || continue
    printf '%s: ' "$pool"
    inspect pool-dumpxml "$pool" --xpath "/pool/@type | /pool/target/path"
done <<< "$pools"
inspect net-list --all
inspect iface-list --all
