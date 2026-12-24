# GeoIP on Kubernetes

A Go API maps a public IPv4 or IPv6 address to a country and caches the result in PostgreSQL. The repository contains the application, the automation that builds a three-node Kubernetes cluster, and the GitOps configuration that deploys each approved release.

[Local demo](#run-the-api-locally) · [Container image](https://github.com/alirezanikooei/geoip-on-kubernetes/pkgs/container/geoip-api) · [Architecture](docs/architecture.md) · [Requirement mapping](#requirement-mapping) · [Deployment](#deployment-order) · [Verification](docs/verification.md) · [Screenshots](docs/verification.md#lab-screenshots)

## Run the API locally

The shortest path to a working example uses Docker Compose. It runs migrations, starts PostgreSQL with temporary storage and exercises the packaged API. No Kubernetes cluster or provider key is needed. See the [application guide](app/README.md) for Go, Docker and download prerequisites.

```bash
cd app
make image
make smoke
```

The smoke test checks that the first lookup returns `MISS`, the next returns `HIT`, and the country code is `US`. It also checks the metrics endpoint and removes the temporary stack. To keep the service running, follow the [interactive demo](app/README.md#run-locally).

### Example request

```http
GET /v1/geoip?ip=8.8.8.8 HTTP/1.1
Host: geoip.lab.test
```

```json
{
  "ip": "8.8.8.8",
  "country_code": "US",
  "country": "United States",
  "attribution": "IP Geolocation by DB-IP https://db-ip.com/"
}
```

The response header `X-Cache` distinguishes a cached result (`HIT`), a fresh lookup stored in PostgreSQL (`MISS`) and a lookup served despite a cache failure (`BYPASS`). A successful HTTP response can therefore coincide with a database incident. A dedicated alert tracks sustained bypasses.

## Request path

```mermaid
flowchart TD
    Client["LAN client"] -->|HTTPS 443| VIP["MetalLB · 192.168.1.210"]
    VIP --> Gateway["Traefik · 2 replicas"]
    Issuer["cert-manager · private CA"] -.->|TLS certificate| Gateway
    Gateway -->|GET /v1/geoip| Service["GeoIP Service"]
    Service --> API["Go API · 2 replicas"]
    API -->|Verified TLS| DB["CloudNativePG writer · 1 primary + 2 standbys"]
    API -->|Provider or cache read failure| MMDB["Local DB-IP Lite database"]
    API -.->|Cache miss| Provider["DB-IP HTTPS API"]
```

The lab release sends uncached public IPs to DB-IP over HTTPS. If the provider fails or the cache cannot be read, the API resolves locally using DB-IP Lite. The standalone chart defaults to local lookups. The gateway exposes only the lookup route over HTTPS. Metrics, health checks and administration stay internal. The hostname is private to the lab. See [HTTPS access](docs/edge.md) for a request using the lab CA without changing DNS.

## GeoIP dashboard

![Grafana showing two available API replicas, request rate, latency, PostgreSQL cache outcomes and local lookups](docs/images/geoip-dashboard.png)

During a short run of repeated lookups, the five-minute window showed 1.72 requests per second, 4.79 ms estimated P95 handler latency and a 99.6% cache hit ratio. The small set of repeated addresses favors cache hits. This example demonstrates [application instrumentation](docs/monitoring.md#geoip-api) and does not measure maximum throughput.

## Requirement mapping

The implementation follows the core requirements and **Option 1** of the SRE challenge. The alternative logging stack is outside this scope. All paths below are in this repository. Run Make targets from the repository root unless indicated.

| Requirement | Implementation | Evidence or check |
|---|---|---|
| Provision virtual machines with Terraform | [libvirt module](terraform/modules/libvirt/main.tf) and [lab inputs](terraform/environments/lab/environment.json) | [Mock tests](terraform/environments/lab/tests/cluster.tftest.hcl), `make verify` |
| Build a three-node cluster with Ansible | [RKE2 playbook](ansible/playbooks/kubernetes.yml), embedded etcd, Calico and Keepalived | `make verify-kubernetes` |
| Monitor Kubernetes and create Grafana dashboards | [Prometheus stack](kubernetes/monitoring/values.yaml), Thanos Query, [storage](kubernetes/monitoring/dashboard.yaml) and [API](kubernetes/monitoring/geoip.json) dashboards | `make verify-monitoring` and [Grafana access](docs/monitoring.md#access-and-troubleshooting) |
| Alert on service and platform failures | [Rules and thresholds](docs/alerting.md), [email routing](kubernetes/alerting/alertmanager.yaml.j2) | `make test-rules`, `make test-alerting` |
| Run a PostgreSQL cluster on Kubernetes | [CloudNativePG cluster](kubernetes/postgres/cluster.yaml.j2) with three local volumes and synchronous replication | `make verify-postgres` checks placement, replication and scraping |
| Accept an IP and return its country in Go | [HTTP handler](app/main.go) and [lookup logic](app/lookup.go) | `make -C app test` |
| Store and reuse results in PostgreSQL | [Cache schema](app/migrations/000001_create_cache.up.sql) and [database access](app/database.go) | `make -C app integration` and [cache demonstration](docs/verification.md#request-and-cache) |
| Automate application deployment with CI/CD | [GitHub Actions](.github/workflows/geoip.yml), [Helm chart](kubernetes/geoip) and [Flux release](gitops/clusters/lab/release.yaml) | [v0.1.3 promotion](docs/verification.md#release-v013) and `make verify-flux` |
| Include custom application metrics in monitoring | [ServiceMonitor](kubernetes/geoip/templates/service.yaml), latency histogram, cache, source and failure counters | `make verify-geoip` checks both Prometheus instances |
| Automate and document the project in one repository | [Make targets](Makefile), [Ansible playbooks](ansible/playbooks), [infrastructure](terraform) and [GitOps manifests](gitops) | [Deployment order](#deployment-order) and [verification guide](docs/verification.md) |

## Deployment order

The lab runs on one Linux KVM host. Each Debian 13 VM has 3 vCPUs, 8 GiB RAM, a 60 GiB root volume and a 30 GiB data volume. Reserve three guest addresses and two VIPs on the bridged LAN. Review [environment isolation](terraform/environments/README.md) and [cluster settings](terraform/environments/lab/cluster.yml) before using another host.

**Review the storage plan first.** Guest preparation writes a disk image directly to dedicated logical volumes. Use a fresh Terraform state for a new environment. The following table is an ordered guide with review points, not an unattended installation script.

| Stage | Actions in order | Guide |
|---|---|---|
| 1. Prepare disks and guests | `make bootstrap-check`, `make bootstrap`, `make guest-check`, `make guests` | [KVM and cloud-init](docs/provisioning.md) |
| 2. Create and verify VMs | `make plan`, inspect `terraform -chdir=terraform/environments/lab show review.tfplan`, then `make provision` and `make verify` | [Plan and apply](docs/provisioning.md#terraform-workflow) |
| 3. Bootstrap Kubernetes | `make kubernetes-check`, `make kubernetes`, `make verify-kubernetes` | [RKE2 and networking](docs/kubernetes.md) |
| 4. Install persistent storage | `make storage`, `make verify-storage` | [OpenEBS LVM](docs/storage.md) |
| 5. Deploy monitoring | `make monitoring`, `make verify-monitoring` | [Prometheus and Grafana](docs/monitoring.md) |
| 6. Configure notifications | `make test-alerting`, then optionally supply SMTP credentials and run `make alerting` | [Alertmanager](docs/alerting.md) |
| 7. Deploy PostgreSQL | `make postgres` includes verification | [CloudNativePG](docs/postgres.md) |
| 8. Deploy the application | `make flux` prepares credentials, installs Flux and verifies the Helm release | [GitOps and release approval](docs/geoip.md) |
| 9. Enable LAN HTTPS | `make edge` installs the gateway and tests it from the hypervisor | [MetalLB, Traefik and TLS](docs/edge.md) |

For a fork, review the [repository URL](kubernetes/flux/source.yaml), the public-main check in the [Makefile](Makefile), the [image repository](kubernetes/geoip/values.yaml) and the [pinned digest](gitops/clusters/lab/release.yaml) together. The example uses a public source and anonymously readable GHCR image. Keep the workstation checkout synchronized with the branch Flux watches.

## Operating boundaries

- All three VMs share one physical host, power supply and storage device. Replication protects against some guest failures. A host failure can take down the entire lab.
- Local volumes stay on their original nodes. PostgreSQL still needs off-host backups, WAL archiving and a tested restore procedure before storing durable production data.
- Grafana uses one SQLite-backed replica. Prometheus stores metrics locally, with no long-term object store. Terraform state is local to the provisioning workstation.
- The API is intended for a trusted LAN. Treat cached IP addresses as sensitive data. Limit access to the private CA, database credentials and deployment branches.

See [architecture and failure behavior](docs/architecture.md) for the reasoning behind these choices. Country data is provided by [DB-IP](https://db-ip.com/). See [dataset licensing and attribution](app/README.md#attribution).
