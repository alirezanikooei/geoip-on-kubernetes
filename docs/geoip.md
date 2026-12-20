# GeoIP Helm deployment

Use the repository root, an existing healthy CNPG cluster, Calico and the
monitoring stack. Use a trusted Linux amd64 Helm 3 CLI (validated with 3.19.0)
in PATH or set GEOIP_HELM to its absolute path. The lab also checks
`.cache/bin/helm` first. The initial install temporarily stages that CLI and
the local chart on one control-plane VM. The admin kubeconfig stays there.

```sh
make geoip-check
make geoip
make verify-geoip
```

The check lints and renders the chart and validates playbook syntax. To inspect
the YAML, run `helm template geoip-api kubernetes/geoip -n geoip`.

## Ownership and credentials

- `make geoip-bootstrap` prepares only the namespace, DatabaseRole and connection
  material. It discovers the primary and grants CONNECT to geoip_runtime as
  the database owner only when missing. Table permissions remain in migrations.
  Run just this target if Flux should perform the first install.
- CNPG generates the geoip_runtime password once. Ansible copies the password
  and public CA into geoip using the Kubernetes API on the control plane.
  No password is passed to Helm. After changing either, rerun bootstrap and
  roll out the API Pods. Automatic credential rotation is not configured.
- `make geoip` includes bootstrap, performs the initial Helm install if absent,
  runs a Helm smoke test, then verifies the deployment. Reruns repeat the
  smoke test and leave existing releases alone. The smoke test writes a cache
  entry for 8.8.8.8 and requires a HIT on the second request.
- Future Flux reconciliation must use releaseName geoip-api and target and
  storage namespace geoip. Only one controller should manage the application.
  The pre-install and pre-upgrade hook runs in database with geoip-db-app.
  Restrict who can modify the chart or run Jobs there, since those permissions
  provide database owner access. The API has only cache CRUD permissions.
  Helm rollback does not revert SQL. Inspect failed migrations before retrying.
- The chart defaults to local DB-IP Lite. Enabling externalAPI sends uncached
  IPs to DB-IP and permits outbound TCP 443 to public IPv4 addresses. Standard
  NetworkPolicy cannot restrict this to a DNS name. The Service is internal.
  Only Prometheus and labeled smoke clients are allowed ingress by the policy.
  Keep access to the geoip namespace restricted.

## Verification

`make verify-geoip` is read-only. It checks rollout, replica count, pinned
image and both Prometheus instances against current Pod names. Run these
additional commands inside an RKE2 server as root.

```sh
kubectl -n database get databaserole geoip-runtime
kubectl -n geoip get deployment,pods,svc,pdb,servicemonitor,networkpolicy -o wide
kubectl -n geoip port-forward svc/geoip-api 8080:80
```

From another shell on that server, use
`curl -i 'http://127.0.0.1:8080/v1/geoip?ip=8.8.8.8'`. A BYPASS header
means the local fallback served the request and database access needs attention.

For failures inspect events in database and geoip, migration Job logs
(`kubectl -n database logs job/geoip-api-migrate`) and smoke Pod logs
(`kubectl -n geoip logs geoip-api-smoke`). Successful hooks are removed.
The smoke client reuses the pinned Python image from the alerting test.
