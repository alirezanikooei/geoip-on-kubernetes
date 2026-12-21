# Running on another libvirt host

Each environment is an independent Terraform root module. Its environment.json
is shared with Ansible. JSON keeps the Python and Ansible readers independent
of a Terraform installation or a second HCL parser. Credentials stay in the
SSH agent or runner secret store.

For a new host copy only the root source, configuration and lock file.
Never copy the Terraform state, plans or .terraform directory. Run from the
repository root and select a fresh directory name.

```bash
mkdir terraform/environments/staging
cp terraform/environments/lab/*.tf terraform/environments/staging/
cp terraform/environments/lab/environment.json terraform/environments/staging/
cp terraform/environments/lab/cluster.yml terraform/environments/staging/
cp terraform/environments/lab/.terraform.lock.hcl terraform/environments/staging/
export SRE_ENV=staging
```

Edit staging/environment.json **before connecting**. It initially points at
the lab. Give each environment exclusive ownership of its VM names, volumes,
seed paths and network addresses. Never redirect a root with existing state
to a different hypervisor. Unset SRE_ENV to return to the lab.

| Input | Owner and effect |
|---|---|
| hypervisor, ansible_user | SSH alias for both tools and account for privileged host preparation |
| pool, vg | Existing active logical pool and its backing volume group |
| image | Mounted cache directory, pinned Debian 13 generic amd64 QCOW2 HTTPS URL and SHA-512 |
| seed_dir | Dedicated subdirectory under /var/lib/libvirt/images for NoCloud ISOs |
| guest_user | Cloud-init account and Ansible connection user |
| bridge, prefix, gateway, dns | Existing LAN bridge and IPv4 network settings |
| nodes | Stable hostname keys, unique MAC and IPv4, vcpu, memory_mib and disk_gib per guest |

Review with `make check-config`, `make bootstrap-check` and `make plan`.
The storage role checks the sum of missing disks and refuses any size change
for an existing LV. Image and cloud-init changes affect new imports only.
A VM rename changes its Terraform identity. Review the saved plan after every
configuration change and regenerate it before applying.

## Operational boundaries

The module supports one x86-64 KVM host per root, a bridged NIC, preallocated
raw block disks, host-passthrough CPU and NoCloud media. Confirm destination
CPU compatibility before migration. Ansible prepares LVM and Debian images.
Terraform owns domain definitions. Downstream inventory uses a map keyed by
hostname with hostname, private_ip, ssh_host and ssh_user fields. Another
provider can implement this output while replacing the libvirt-specific steps.

The lab runs on a single physical host with local state. Before shared CI
applies, migrate each root to its own secured, backed-up remote backend with
locking, restrict runner credentials, and require reviewed plans. Validate
backup recovery and capacity. Independent physical hosts and a tested failure
strategy are needed to tolerate losing this hypervisor.
