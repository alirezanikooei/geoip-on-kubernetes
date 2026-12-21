# Verification guide

[Requirements](../README.md#requirement-mapping) · [Architecture](architecture.md) · [Deployment](../README.md#deployment-order)

## What was observed

These results describe the example lab at the time of verification. Current status can change independently of this document.

| Area | Observed result | Evidence |
|---|---|---|
| Application release | All eight jobs passed for `geoip-v0.1.3`. GitHub Actions published the image and automatically opened PR #2. | [Tagged workflow run](https://github.com/alirezanikooei/geoip-on-kubernetes/actions/runs/50774727437) |
| Promotion | A reviewer approved the single digest change. Merging PR #2 updated the desired image on `main` at `c0c81d1`. | [Release evidence](#release-v013) |
| Database | Three instances were ready. The writer had two streaming replication candidates and one required synchronous acknowledgement. | [Replication checks](postgres.md#inspection) |
| Monitoring | Both Prometheus replicas scraped both API pods. Grafana reported the 12-panel dashboard as provisioned. The three GeoIP alerts were healthy and inactive. | [Dashboard and rule verification](monitoring.md#geoip-api) |
| LAN access | The hypervisor verified the certificate chain and hostname over TLS 1.3. Repeated lookups returned HTTP 200 and `HIT`. Requests to `/metrics`, `/readyz` and `/version` returned 404. | [External verification playbook](../ansible/playbooks/verify-edge.yml) |

## Release v0.1.3

[PR #2](https://github.com/alirezanikooei/geoip-on-kubernetes/pull/2) changed [one line in the Flux release](https://github.com/alirezanikooei/geoip-on-kubernetes/pull/2/files). Before approval, both pods still ran v0.1.2. The merge selected the following image digest for v0.1.3.

```text
sha256:6082cb4addf6915d0edd1e88972b5430c41d28c39bc2aa04c2db205ab91eccea
```

To verify the rollout, run `make verify-flux` from a checkout synced with `main`. Confirm that both running containers report the expected digest with the command below. The workflow verifies publication and promotion. Cluster verification requires separate access.

```bash
kubectl -n geoip get pods -l app.kubernetes.io/instance=geoip-api \
  -o custom-columns=NAME:.metadata.name,IMAGE:.status.containerStatuses\[0\].imageID
```

The previous release required a manually opened PR. Enabling GitHub Actions to create pull requests allowed v0.1.3 to complete that step automatically. A human still reviewed and merged the change.

## Lab screenshots

### HTTPS lookup and cache reuse

Two consecutive HTTPS requests for `8.8.4.4` returned the same country and HTTP 200. The first response shows `X-Cache: MISS` and the second shows `X-Cache: HIT`. The API sets `Cache-Control: no-store` to prevent HTTP response caching. The lookup cache lives in PostgreSQL.

![Two curl requests using the lab CA showing a cache miss followed by a hit](images/https-cache.png)

### PostgreSQL placement and replication

CloudNativePG reports three ready instances on three different nodes, each with a bound 10 GiB claim. Both standbys are streaming. The `ANY 1` setting requires one synchronous standby acknowledgement for normal commits.

![CloudNativePG health, node placement, bound volumes and two streaming quorum candidates](images/postgres-ha.png)

### GitOps and HTTPS gateway

This earlier v0.1.2 screenshot shows both Flux Kustomizations applied the same revision, `dcea646`. Helm revision 3 passed its test. The two API pods ran on separate nodes, Traefik exposed port 443 at `192.168.1.210`, and the Gateway was programmed with both certificates ready.

![Flux reconciliation, API pods, Traefik Service, Gateway, certificates and HTTPRoute](images/flux-gateway.png)

### Notification delivery

The inbox shows a grouped `KubeDeploymentReplicasMismatch` warning at 12:11 AM and its resolution at 12:16 AM. These timestamps reflect email delivery. The [synthetic notification test](alerting.md#end-to-end-test) provides a repeatable check without disrupting a workload.

![Firing and resolved warning emails for a deployment replica mismatch](images/alert-email.png)

### Kubernetes monitoring

The cluster dashboard shows 18.1% CPU utilization and 49.4% memory utilization at capture time. CPU requests accounted for 80% of capacity, which matters when scheduling additional workloads. See the [GeoIP dashboard](../README.md#geoip-dashboard) for request latency and cache behavior.

![Cluster CPU and memory utilization, requests and namespace breakdown](images/cluster-resources.png)

<details>
<summary>Network bandwidth, packet rates and storage I/O by namespace</summary>

![Receive and transmit bandwidth by namespace](images/network-bandwidth.png)

![Transmitted bandwidth, packet rates and dropped receive packets](images/network-packets.png)

![Dropped transmit packets, read and write operations, and storage throughput](images/storage-io.png)

</details>

## Checks without a cluster

Start at the repository root. See the [app prerequisites](../app/README.md#run-locally). Terraform initialization downloads the provider. The Terraform tests use a mock provider. Rule tests require Helm 3, promtool and PyYAML.

```bash
make check-config
make init
terraform -chdir=terraform/environments/lab test
make -C app test
make -C app integration
bash .github/scripts/test-promote.sh
make test-rules
```

The integration test starts a disposable PostgreSQL container with TLS and applies migrations twice. It downloads the pinned country database if necessary. The rule tests evaluate synthetic time series, including recovery and low-traffic cases, without sending email.

## Checks against an existing deployment

Use the provisioning checkout with Terraform state, current main and verified SSH access. The Ansible inventory comes from Terraform outputs. For a jump host, set the guest-only SSH options described in [monitoring](monitoring.md#installation).

```bash
make verify
make verify-kubernetes
make verify-postgres
make verify-monitoring
make verify-flux
make verify-edge
```

The Flux check includes `make verify-geoip`. It waits for the local Git revision, checks the Helm test, compares the pod image and replica count to the release, and checks both Prometheus instances. The edge check also saves the public CA locally and issues an application request that can populate the cache.

Run the following separately when their side effects are appropriate.

| Command | Effect |
|---|---|
| `make verify-storage` | Creates temporary claims and pods to test writes and remounts on each node. |
| `make test-alerting` | Creates a temporary receiver and synthetic rule. Waits for firing and resolved webhooks, then attempts cleanup. |
| `make test-alerting-email` | Sends real test messages through the configured SMTP route. Check the recipient inbox. |

## Request and cache

From a workstation with LAN access and the exported public CA, run the same request twice. The explicit address preserves hostname verification without a DNS record.

```bash
for attempt in 1 2; do
  curl -fsSi --noproxy '*' --cacert .cache/edge/lab-ca.crt \
    --resolve geoip.lab.test:443:192.168.1.210 \
    'https://geoip.lab.test/v1/geoip?ip=8.8.8.8'
done
```

The first response can already be a hit because the Helm test uses this address. The second should report `X-Cache: HIT`. To observe a deterministic cold cache, use the [isolated smoke test](../README.md#run-the-api-locally). Avoid deleting rows in the deployed database.

To issue the request from the hypervisor instead, run this from the checkout. The public CA is streamed over SSH.

```bash
ssh bazinga "curl -fsSi --noproxy '*' --cacert /dev/stdin \
  --resolve geoip.lab.test:443:192.168.1.210 \
  'https://geoip.lab.test/v1/geoip?ip=8.8.8.8'" < .cache/edge/lab-ca.crt
```

On an RKE2 server as root, inspect only the demonstration address and the replication state.

```bash
primary=$(kubectl -n database get clusters.postgresql.cnpg.io geoip-db -o jsonpath='{.status.currentPrimary}')
kubectl -n database exec "$primary" -c postgres -- psql -d geoip \
  -c "SELECT ip, country_code, expires_at FROM public.geoip_cache WHERE ip = '8.8.8.8';" \
  -c 'SELECT application_name, state, sync_state FROM pg_stat_replication;'
```

## Inspect delivery and networking

Run on a server with node-local kubectl access. Check for the same Git revision on both Kustomizations, a successful Helm test, two ready API pods and a programmed Gateway.

```bash
kubectl get nodes
kubectl -n flux-system get gitrepositories,kustomizations,helmreleases
kubectl -n geoip get pods,httproutes -o wide
kubectl -n edge-system get services,gateways,certificates
kubectl -n database get clusters.postgresql.cnpg.io,pvc
```

For traffic charts, generate requests using the [dashboard example](monitoring.md#geoip-api) and allow at least two scrape intervals. A quiet lab can have empty error, latency or provider panels. Do not induce a production fault to populate a panel.

None of these checks proves recovery after loss of the physical host, a PostgreSQL failover under write load or a restore from off-site backup. Plan those drills separately and measure recovery time and data loss.
