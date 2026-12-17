# SRE challenge

## Verify remote libvirt access

Run from the repository root on a machine with Terraform 1.6 or newer (1.x),
OpenSSH and access to the hypervisor's system libvirt socket. Configure a trusted
SSH host alias and verify its host key before running unattended.

```bash
export TF_VAR_libvirt_uri='qemu+sshcmd://my-hypervisor/system'
terraform -chdir=terraform/environments/lab init -input=false
terraform -chdir=terraform/environments/lab validate
terraform -chdir=terraform/environments/lab plan -input=false
```

Replace `my-hypervisor` with your SSH alias. Keep keys in your SSH agent or
SSH configuration. Commit the generated `.terraform.lock.hcl` after reviewing it.

The plan reads host metadata and should show the CPU model as an output.
There are no managed resources yet. Stop after the plan. Choose a shared
state backend with locking before provisioning VMs.

## Terraform workflow

Run these commands from `terraform/environments/lab`. The examples above use
`-chdir` to select this same root module from the repository root.

| Command | When to use it | Effect |
|---|---|---|
| `export TF_VAR_libvirt_uri=...` | Each new shell | Supplies the input variable to Terraform processes started from that shell. |
| `terraform init` | First checkout or after changing backend, provider requirements or module sources | Initializes state storage and installs dependencies. With no backend block, state defaults to local storage. |
| `terraform fmt -check` | After editing | Reports formatting differences. Run `terraform fmt` to fix them. |
| `terraform validate` | After editing | Checks configuration against provider schemas. Connectivity is checked separately. |
| `terraform plan` | Before changing infrastructure | Reads current data, refreshes managed resources by default and previews changes. |
| `terraform plan -out=lab.tfplan` | When preparing an approved change | Saves the proposed actions. Keep this potentially sensitive file out of Git. |
| `terraform show lab.tfplan` | Before applying a saved plan | Displays the saved actions for review. |
| `terraform apply lab.tfplan` | Only after reviewing and approving that plan | Executes the saved plan without a second approval prompt and records state. |
| `terraform output` | After applying | Reads root outputs from state. |

The dependency lock file records provider versions and checksums. State locking
is a separate backend feature that coordinates concurrent writers.

## Inspect lab storage and networks

From the repository root, run `./scripts/inspect-libvirt.sh qemu+ssh://my-hypervisor/system`
with a recent virsh client. The script uses a read-only libvirt connection.
The virsh SSH transport uses a different scheme from the Terraform provider.
Check pool paths and free space before selecting a disk location. Pools can
share one underlying filesystem, so avoid adding their capacities together.

## Bootstrap one raw root disk per VM

The lab inventory uses the SSH alias `bazinga`, root, and the existing logical
libvirt pool `pool-2` backed by `fast-vg`. Adapt these in
`ansible/inventories/lab/hosts.yml`. Verify the SSH host key first.
The controller needs Make and ansible-core. The host needs Python 3, LVM2,
an active logical pool and system libvirt with virsh.

From the repository root run `make bootstrap-check` for read-only checks.
Review the missing disks before running `make bootstrap`. This reserves three
60 GiB thick LVs (180 GiB total), refreshes the pool and verifies each path.
The defaults in `ansible/roles/libvirt_storage/defaults/main.yml` map each
VM name directly to its own block device, e.g. /dev/fast-vg/sre-node-01.

Ansible owns these disks. Terraform should attach them as raw block devices.
No host filesystem or shared mount is needed. The disks start blank and
require a guest image before boot. Keep them across VM replacement. The role
does not resize, format or delete disks. Reserve the sre_managed tag for
these volumes. Repeat `make bootstrap` to verify convergence (changed=0).
