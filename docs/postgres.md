# GeoIP PostgreSQL

Run from the repository root after storage and monitoring are healthy.

```sh
make postgres-check
make postgres
make verify-postgres
```

The first command checks inventory and syntax. The second includes both checks
and verification. Repeat the last command independently after maintenance.
Ansible uses the server's kubeconfig. RKE2 installs two operator replicas with
leader election in cnpg-system. The operator creates three PostgreSQL 17
instances in database, each on a separate VM with a 10 GiB local-lvm PVC.
Allow time for initial pulls and streaming base backups.

The official GHCR images are pinned to Linux amd64 manifests. For an existing
mirror that serves the same repositories and digests, set CNPG_IMAGE_PREFIX
to the registry and path replacing ghcr.io/cloudnative-pg (without scheme or
trailing slash). Keep it set on later runs. Changing the prefix can roll pods.
Chart downloads still require access to the official chart index and GitHub
releases. Check the digests again when upgrading.

## Inspection

Run as root inside a server.

```sh
kubectl -n cnpg-system get deployments
kubectl -n database get clusters.postgresql.cnpg.io,pods,pvc,svc -o wide
primary=$(kubectl -n database get clusters.postgresql.cnpg.io geoip-db -o jsonpath='{.status.currentPrimary}')
kubectl -n database exec "$primary" -c postgres -- psql -d geoip -c 'SHOW synchronous_standby_names' -c 'SELECT application_name,state,sync_state FROM pg_stat_replication'
```

Expect two streaming rows with quorum status. Normal commits require the
primary and one standby to flush WAL. Without an eligible standby writes
can wait indefinitely. Clients should set deadlines and reconnect to
geoip-db-rw.database.svc.cluster.local on port 5432 after promotion.
The generated geoip-db-app Secret in database holds the geoip owner's
credentials. Keep them out of Git and logs. Plan a separate least-privilege
runtime role when defining the application schema.

Verification expects full redundancy, three bound claims and three healthy
scrape targets on each Prometheus. A degraded cluster can still serve traffic.
For installation failures inspect the helm-install-cnpg Job in kube-system,
operator logs and database namespace events before retrying.

Local volumes stay on their nodes. A permanent node loss requires replacement
capacity and replica recovery. All VMs share one physical host and NVMe.
Retain protects released PVs only while the underlying storage survives.
Destroying guest disks can lose the entire database. Off-host backups, WAL
archiving and a tested restore are still needed before storing durable data.

The operator rollout wait is 10 minutes. Database readiness allows 360 retries
at 10-second intervals (about an hour plus command time) for cold image pulls.
Both checks return as soon as ready. For a shorter verification after bootstrap,
run the verification playbook with Ansible extra variable postgres_ready_retries.
If a wait expires, inspect events in cnpg-system and database. Kubernetes keeps
reconciling after Ansible exits. Rerun make postgres to resume installation.
