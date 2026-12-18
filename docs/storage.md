# OpenEBS Local PV LVM

Each VM gets a dedicated 30 GiB thick LV from fast-vg, attached as a raw
VirtIO disk. Ansible checks the serial and size before creating k8s-vg in
the guest. OpenEBS allocates one thick LV per claim inside that VG.
The guest OS, container images and etcd remain on the root disk.

## Deployment

For a fresh build, follow the [provisioning guide](../README.md).
Ansible creates root and data LVs during `make bootstrap`. Terraform
attaches both disks and the seed ISO in the domain definition during
`make provision`. Never attach disks manually. For existing control planes,
review hardware updates one server at a time and run `make verify-kubernetes`
between changes. A domain update may restart the VM.

Once Kubernetes is healthy, run from the repository root.

1. `make storage-check` verifies the chart and image cache, checks the host
   pool and LV tags, and requires a clean Terraform plan. Exit 2 means
   pending infrastructure changes. Review those before initializing VGs.
2. `make storage` repeats the preflight, installs lvm2, enables dm_snapshot, creates the guest VGs
   only on blank disks, preloads missing images and deploys the chart through
   the RKE2 Helm controller. It checks the rollout and CSI registration on
   every node before applying local-lvm. Guest apt repositories must be reachable.
3. `make verify-storage` checks the class and runs a separate 128 MiB write
   and remount test on each node. A generated class uses the same parameters
   with Delete so the test can clean up. Failed tests can leave resources.
   Inspect them from a server as root with `kubectl -n openebs get pods,pvc`
   and `kubectl get sc,pv`. Inspect Helm failures with
   `kubectl -n kube-system describe helmchart lvm-localpv`.

Ansible-managed LVs survive terraform destroy. Recreating the control plane
loses PV metadata unless restored. Back up data and cluster state separately.

## Cache and versioning

The amd64 chart and image digests are pinned in scripts/cache-storage.py.
Keep .cache/storage on the workstation for rebuilds. Run `make cache-storage`
to populate it independently. Docker Hub images use docker.arvancloud.ir.
If that mirror times out, retry with
`STORAGE_DOCKER_MIRROR=docker.iranserver.com make cache-storage`.
Downloads must match the pinned digests. The CSI sidecars come from
registry.k8s.io on the workstation. The test reuses the installed RKE2
klipper-helm image. Recheck its tag on RKE2 upgrades. The chart reuses
RKE2's existing snapshot controller and snapshot CRDs.

## Workload behavior

Request storageClassName local-lvm explicitly. WaitForFirstConsumer delays
allocation until Kubernetes selects a node. Allow for VG metadata and leave
headroom for expansion. Retain preserves a released PV and its data for
manual recovery or reclamation. Monitor free space per node.

A local volume stays on its node. Spread PostgreSQL instances across nodes,
give each its own PVC and use database replication and independent backups.
A single Prometheus replica cannot follow its disk to another node. All
three lab disks share one physical host and NVMe failure domain.
