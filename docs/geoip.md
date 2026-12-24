# GeoIP Helm deployment

The lab uses Flux 2.10.2. Run from a Linux amd64 checkout with Python 3,
PyYAML, curl, Git, Ansible and Helm 3 on PATH (or set GEOIP_HELM).
Start with healthy CNPG, Calico and monitoring. The Kubernetes admin
kubeconfig stays on the control plane.

```sh
make flux-check
git status --short --branch
make flux
make verify-flux
```

The check downloads a checksum-pinned Flux CLI to .cache/bin on first use,
renders the controllers, builds the lab overlay offline and validates Helm
and Ansible. Bootstrap requires clean deployment files and HEAD matching
public main. It prepares credentials, installs controllers and RBAC, then
connects Git. Server-side apply may report changed even on a rerun.
`make geoip` is an alias for the same bootstrap. Verification is included
and can be repeated independently from an up-to-date main checkout.

## Delivery

The source controller polls public main every minute without a Git token.
The kustomize controller reconciles `gitops/clusters/lab` and, after gateway
bootstrap, `gitops/edge/lab`. The Helm
controller manages geoip-api in geoip, using the existing release history
in that namespace. Expect an upgrade on adoption, including migration and
a Helm test that checks a second lookup for 8.8.8.8 is a cache HIT.
On a fresh cluster Flux installs the release. Failed upgrades have one
retry with rollback. Drift correction is enabled. Application pruning is disabled so
removing the release file does not uninstall it. Do not delete the live
HelmRelease, which can trigger uninstall.

Promote an image by reviewing a change to spec.values.image.digest in
gitops/clusters/lab/release.yaml. Publishing an image alone does not deploy
it. Bump kubernetes/geoip/Chart.yaml version for any chart change, since
ChartVersion skips unchanged versions. Revert a digest commit to roll back
an image. For a chart rollback publish the previous content at a new version.
Changes to kubernetes/flux or controller pins require another bootstrap.

Protect main and review changes to both the chart and GitOps path. This
installation assumes a dedicated flux-system namespace. Controllers watch
that namespace and have no cluster-admin binding. Helm can manage release
Secrets and workloads in geoip and run Jobs in database. Job creation can
indirectly access database credentials. Do not grant untrusted users merge
or reconciliation access.

To troubleshoot on a server as root, inspect the first unhealthy resource.

```sh
kubectl -n flux-system get deployments,gitrepositories,kustomizations,helmcharts.source.toolkit.fluxcd.io,helmreleases
kubectl -n flux-system describe helmrelease geoip-api
kubectl -n flux-system get events --sort-by=.metadata.creationTimestamp
```

## Ownership and credentials

- `make geoip-bootstrap` prepares only the namespace, DatabaseRole and connection
  material. It discovers the primary and grants CONNECT to geoip_runtime as
  the database owner only when missing. Table permissions remain in migrations.
  Run just this target if Flux should perform the first install.
- CNPG generates the geoip_runtime password once. Ansible copies the password
  and public CA into geoip using the Kubernetes API on the control plane.
  No password is passed to Helm. After changing either, rerun bootstrap and
  roll out the API Pods. Automatic credential rotation is not configured.
- The pre-install and pre-upgrade hook runs in database with geoip-db-app.
  Restrict who can modify the chart or run Jobs there, since those permissions
  provide database owner access. The API has only cache CRUD permissions.
  Helm rollback does not revert SQL. Inspect failed migrations before retrying.
- The chart defaults to local DB-IP Lite. The lab release sets `externalAPI: true`, which sends uncached
  IPs to DB-IP and permits outbound TCP 443 to public IPv4 addresses. Standard
  NetworkPolicy cannot restrict this to a DNS name. The Service is internal.
  The chart permits Prometheus and smoke clients. The optional edge overlay
  adds access from the Traefik pods for the HTTPS route.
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

## Release approval

Run `bash .github/scripts/test-promote.sh` from the repository root to test
against a temporary local remote with a simulated GitHub CLI.

Before releasing, enable **Allow GitHub Actions to create and approve pull
requests** in Settings → Actions → General. Keep default token permissions
read-only. Protect main with required pull requests, one approving review,
dismissal of stale approvals and no bypass. Protect geoip-v* tags against
unauthorized creation, updates and deletion. The workflow never approves
or merges. The repository rules enforce review for all writers.

Tag a reviewed commit on main with a fresh geoip-vX.Y.Z tag. After tests,
scanning and publication, the promotion job uses the push digest and the
built-in GitHub token to propose a single change on promote/geoip-vX.Y.Z.
No PAT or cluster credentials are required. Check the release run, compare
the PR digest to the publish summary and review the migrations. Close stale
proposals. If satisfied, approve and merge. Flux picks up main automatically.
The application workflow excludes digest-only changes, so merging does
not publish another image. Pull main locally and run `make verify-flux`.

If PR creation fails after publication, correct permissions and re-run
only the failed job. A matching remote branch can be reused. Existing
PRs, including closed ones, are left alone. Never reuse a release tag.
