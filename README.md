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
The plan now includes the VM domains. Review the steps below before applying.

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
The shared lab configuration in `terraform/environments/lab/lab.json` maps each
VM name directly to its own block device, e.g. /dev/fast-vg/sre-node-01.

Ansible owns these disks. Terraform attaches them as raw block devices.
No host filesystem or shared mount is needed. The disks start blank and
require a guest image before boot. Keep them across VM replacement. The role
does not resize, format or delete disks. Reserve the sre_managed tag for
these volumes. Repeat `make bootstrap` to verify convergence (changed=0).

## Provision Debian guests

Review `terraform/environments/lab/lab.json` before populating disks. Confirm the
bridge, gateway, DNS and IP reservations on the LAN. Keep the three IPs outside
the dynamic DHCP range. Adjust the SSH alias in the inventory and override
`TF_VAR_libvirt_uri` if needed. Both must identify the same hypervisor.

The controller needs an SSH agent or key for the guests. The default public
key is `~/.ssh/id_ed25519.pub`. Override `GUEST_PUBLIC_KEY` with a public key
file path. The host needs qemu-img, xorriso, curl or HTTPS access through
Python, and a mounted image cache (lab default /downloads).

1. Run `make bootstrap` once for the dedicated disks.
2. Run `make guest-check` to validate host tools, render guest YAML and check
   pending LVs for signatures and open devices. Check mode skips writes.
3. Run `make guests` to download the dated Debian 13 generic QCOW2, verify
   SHA-512, build NoCloud seed ISOs and convert the image **directly onto each
   pending LV**. Use only dedicated empty disks. Signature checks cannot
   detect all data. Keep other writers off these devices. Successful imports
   receive the sre_debian13 tag. If an import is interrupted, inspect the LV
   before recovery. Never clear signatures just to bypass a failed check.
4. Run `make plan` to initialize, validate and save lab.tfplan. Review the
   domain names, device paths, MAC addresses and resource sizes. Expect three
   creations for an empty state. A saved plan is sensitive and machine-local.
5. Run `make provision` to check image tags and seed presence and apply the
   saved plan **without another prompt**. Keep the local state private and
   backed up. Use one controller until migration to a locking shared backend.
6. Verify guest SSH host keys against the trusted console before connecting.
   For an isolated trusted lab, an explicit trust-on-first-use option is
   `ANSIBLE_SSH_COMMON_ARGS='-o StrictHostKeyChecking=accept-new' make verify`.
   Otherwise populate known_hosts with verified keys and run `make verify`.
   The inventory script reads Terraform outputs. Verification waits for SSH
   and cloud-init, checks hostname and sudo, and reports root capacity.
7. Run `make plan` again to check convergence. Investigate unexpected changes.

The seed sets a key-only debian user, static network and root disk growth on
first boot. Treat initialized guest identity and network settings as fixed.
Changing the JSON or key does not reconfigure a previously seeded guest.
Terraform manages domain definitions only. Removing a VM leaves the LV and
seed intact. All guests share one physical failure domain.
