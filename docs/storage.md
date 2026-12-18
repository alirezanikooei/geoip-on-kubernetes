# OpenEBS Local PV LVM

Each VM gets a dedicated 30 GiB thick LV from fast-vg, attached as a raw
VirtIO disk. Ansible checks the serial and size before creating k8s-vg in
the guest. OpenEBS allocates one thick LV per claim inside that VG.
The guest OS, container images and etcd remain on the root disk.

## Existing RKE2 cluster

Run from the repository root with the usual Terraform and SSH environment.
Run each command separately and stop on error.

1. `make storage-check` verifies or builds the local chart and image cache,
   checks the host pool, tags, capacity and VM definitions, and validates Terraform.
2. `make storage-attach` reserves missing host LVs tagged sre_data and hot-plugs
   vdb into both live and persistent domain definitions. No reboot is requested.
   It finishes with a fresh Terraform plan. Expect no changes. If there is a
   diff, inspect it before proceeding. Never apply a pre-attachment plan.
3. `make storage` installs lvm2, enables dm_snapshot, creates the guest VGs
   only on blank disks, preloads missing images and deploys the chart through
   the RKE2 Helm controller. It checks the rollout and CSI registration on
   every node before applying local-lvm. Guest apt repositories must be reachable.
4. `make verify-storage` checks the class and runs a separate 128 MiB write
   and remount test on each node. A generated class uses the same parameters
   with Delete so the test can clean up. Failed tests can leave resources.
   Inspect them from a server as root with `kubectl -n openebs get pods,pvc`
   and `kubectl get sc,pv`. Inspect Helm failures with
   `kubectl -n kube-system describe helmchart lvm-localpv`.

For fresh builds, make bootstrap allocates both disk sets. Terraform attaches
both during VM creation. After Kubernetes is healthy, start at step 3.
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

## Existing domains with stale disk lists

The libvirt provider may keep only the original disks during refresh, even
when both domain definitions contain vdb. Exit 2 from the final plan means
changes remain. Check the disk sources and serials before continuing.
If only the expected disk list differs, run `bash scripts/reconcile-storage.sh`
from the repository root after host allocation. This one-time migration
uses targeted interactive Terraform applies. Review each plan and approve
only one in-place domain update with vda unchanged, vdb as the data disk
and sda as the original seed. A VM may restart. If a health check fails,
wait for recovery, verify the cluster and rerun the script. Do not proceed
to guest initialization until the full plan is clean.
