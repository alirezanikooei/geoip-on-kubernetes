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

## Bootstrap hypervisor storage

The lab inventory uses the SSH alias `bazinga` and root. For another host,
edit `ansible/inventories/lab/hosts.yml` and use root or a user with sudo.
Verify the host key first. The controller needs Make and Ansible. The Debian
host needs Python 3, LVM2, e2fsprogs, util-linux and working system libvirt
with virsh. Install missing controller collections with
`ansible-galaxy collection install -r ansible/requirements.yml`.

From the repository root, run `make bootstrap-check` to check capacity,
names, mount conflicts and ownership. This read-only preflight skips writes
and post-creation checks, so zero changes does not mean storage already exists.

Review the inventory and defaults before running `make bootstrap`. This reserves
300 GiB in fast-vg for a tagged sre-lab LV, creates ext4, updates /etc/fstab,
mounts /var/lib/libvirt/sre-lab and starts a persistent directory pool with
autostart. The play verifies the mount source and active pool. The LV remains
allocated across VM rebuilds. The role refuses automatic resizing or adoption
of untagged LVs. Keep the sre_managed tag reserved for this role.

Repeat `make bootstrap` to test convergence. Expect changed=0 on the second
successful run. If interrupted, inspect the LV, mount and pool before retrying.
Avoid placing VM images on the host root filesystem.
