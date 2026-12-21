# GeoIP on Kubernetes

This repository provisions a three-node RKE2 cluster on KVM for an IP-to-country API.
The infrastructure includes Keepalived, Calico, OpenEBS LocalPV, CloudNativePG,
Prometheus, Thanos Query, Grafana and [Alertmanager](docs/alerting.md).
See the [Go API and local Docker quickstart](app/README.md). The [GeoIP workflow](.github/workflows/geoip.yml) checks changes and publishes tagged images to GHCR.

The example lab runs on a single hypervisor. Replicas tolerate some VM failures,
but the physical host and storage remain shared failure domains. Review the
lab settings before provisioning disks or starting VMs.

## Review the environment

Use Terraform 1.7+ (1.x), Python 3, Make, ansible-core and OpenSSH.
The lab uses [one shared configuration](terraform/environments/lab/environment.json).
Terraform and Ansible use its hypervisor alias. Verify that alias and host key
in OpenSSH. The SSH-configured account needs system libvirt access. Ansible
uses the configured management user with privilege escalation. Supply private
credentials separately. The former TF_VAR_libvirt_uri override is retired.

Run from the repository root. These checks do not provision resources.

```bash
make check-config
make init
terraform -chdir=terraform/environments/lab test
make bootstrap-check
```

The tests use a mock provider. Review and commit the provider lock file.
See [environment isolation and deployment constraints](terraform/environments/README.md)
before targeting a second host.

## Terraform workflow

Run these commands from `terraform/environments/lab`. Make targets run from the repository root.

| Command | When to use it | Effect |
|---|---|---|
| `terraform init` | First checkout or after changing backend, provider requirements or module sources | Initializes state storage and installs dependencies. With no backend block, state defaults to local storage. |
| `terraform fmt -check` | After editing | Reports formatting differences. Run `terraform fmt` to fix them. |
| `terraform validate` | After editing | Checks configuration against provider schemas. Connectivity is checked separately. |
| `terraform plan` | Before changing infrastructure | Reads current data, refreshes managed resources by default and previews changes. |
| `terraform plan -out=review.tfplan` | When preparing an approved change | Saves the proposed actions. Keep this potentially sensitive file out of Git. |
| `terraform show review.tfplan` | Before applying a saved plan | Displays the saved actions for review. |
| `terraform apply review.tfplan` | Only after reviewing and approving that plan | Executes the saved plan without a second approval prompt and records state. |
| `terraform output` | After applying | Reads root outputs from state. |

The dependency lock file records provider versions and checksums. State locking
is a separate backend feature that coordinates concurrent writers.

## Inspect lab storage and networks

From the repository root, run `./scripts/inspect-libvirt.sh qemu+ssh://my-hypervisor/system`
with a recent virsh client. The script uses a read-only libvirt connection.
The virsh SSH transport uses a different scheme from the Terraform provider.
Check pool paths and free space before selecting a disk location. Pools can
share one underlying filesystem, so avoid adding their capacities together.

## Bootstrap root and data disks

The lab inventory uses the SSH alias `bazinga`, root, and the existing logical
libvirt pool `pool-2` backed by `fast-vg`. Adapt these in
`terraform/environments/lab/environment.json`. Verify the SSH host key first.
The controller needs Make and ansible-core. The host needs Python 3, LVM2,
an active logical pool and system libvirt with virsh.

From the repository root run `make bootstrap-check` for read-only checks.
Review the missing disks before running `make bootstrap`. This reserves three
60 GiB root LVs and three 30 GiB data LVs (270 GiB total), refreshes the pool and verifies each path.
The shared lab configuration in `terraform/environments/lab/environment.json` maps each
VM name directly to its own block device, e.g. /dev/fast-vg/sre-node-01.

Ansible owns these disks. Terraform attaches them as raw block devices.
No host filesystem or shared mount is needed. The root disks start blank and
require a guest image before boot. Keep them across VM replacement. The role
does not resize, format or delete disks. Reserve the sre_managed tag for
these root volumes and sre_data for data volumes. Repeat `make bootstrap` to verify convergence (changed=0).

## Provision Debian guests

Review `terraform/environments/lab/environment.json` before populating disks. Confirm the
bridge, gateway, DNS and IP reservations on the LAN. Keep the three IPs outside
the dynamic DHCP range.

The controller needs an SSH agent or key for the guests. The default public
key is `~/.ssh/id_ed25519.pub`. Override `GUEST_PUBLIC_KEY` with a public key
file path. The host needs qemu-img, xorriso, HTTPS access through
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
4. Run `make plan` to initialize, validate and save review.tfplan. Review the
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

## Kubernetes

Review the [RKE2 deployment and recovery notes](docs/kubernetes.md) and
[environment settings](terraform/environments/lab/cluster.yml). Reserve the
VIP outside DHCP, then run these targets in order from the repository root.

```bash
make kubernetes-check
make kubernetes
make verify-kubernetes
```

For rebuilds, run `make cache-rke2` before retiring the guests and select
`make kubernetes RKE2_SOURCE=local` on fresh guests. Use `make root-kubectl`
to configure an existing cluster for node-local administration.
See the [cache and access instructions](docs/kubernetes.md#reuse-the-rke2-archives).

## Persistent storage

See [OpenEBS LVM deployment and verification](docs/storage.md) for running clusters
and fresh builds. Terraform owns all VM disk attachments.

## Monitoring

See [RKE2 monitoring deployment and verification](docs/monitoring.md).

## PostgreSQL

See [CloudNativePG deployment and replication checks](docs/postgres.md).

## GeoIP deployment

See the [Flux GitOps, Helm deployment, database bootstrap and verification guide](docs/geoip.md).

## HTTPS gateway

See [LAN access, private TLS, and verification](docs/edge.md) after deploying Flux.
