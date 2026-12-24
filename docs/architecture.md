# Architecture and failure behavior

[Request path](../README.md#request-path) · [Verification guide](verification.md) · [Deployment order](../README.md#deployment-order)

## Provisioning and ownership

The lab separates disk creation, VM lifecycle and workload reconciliation. A VM replacement should not implicitly delete a database volume. Conversely, recreating the VM alone cannot restore Kubernetes metadata.

```mermaid
flowchart TD
    Inputs["environment.json · host, network and guests"]
    Inputs --> Disks["Ansible · allocate root and data LVs"]
    Inputs --> TF["Terraform · libvirt domains"]
    Disks --> Seed["Verified Debian image and NoCloud seed"]
    Seed --> TF
    TF --> Inventory["Terraform outputs · guest inventory"]
    Inventory --> RKE["Ansible · RKE2 and Calico"]
    RKE --> Platform["RKE2 Helm controller · platform charts"]
    RKE --> Flux["Flux · application and routing"]
    Platform --> Storage["OpenEBS LVM"]
    Platform --> Monitor["Prometheus stack"]
    Platform --> DB["CloudNativePG operator"]
    Platform --> Edge["MetalLB, Traefik and cert-manager"]
```

| Owner | Scope | Change procedure |
|---|---|---|
| Ansible on the hypervisor | Host logical volumes, image preparation and seed ISOs | Inspect blank devices and tags before writes. Existing guests keep their first-boot identity. |
| Terraform | VM definitions, CPU, memory, interfaces and disk attachments | Review a saved plan. The provisioning target rejects domain deletion and multiple in-place domain updates in one apply. |
| Ansible on the guests | RKE2, Keepalived, guest volume groups and controller bootstrap | Connect over SSH. The Kubernetes admin kubeconfig stays on a server. |
| RKE2 Helm controller and operators | Platform releases, database reconciliation and certificates | Edit the corresponding platform inputs and run the documented Make target. |
| Flux | Application HelmRelease, HTTPRoute and gateway access policy | Merge reviewed changes to the watched Git paths. |

### Two addresses, two failure decisions

The three VMs run Kubernetes control-plane components, embedded etcd and application workloads. Two of three etcd members form a quorum. Calico provides pod networking and enforces NetworkPolicy.

| Lab address | Owner | Purpose |
|---|---|---|
| `192.168.1.200` | Keepalived | The selected server checks supervisor port 9345 and local API readiness. Clients use the API on port 6443. |
| `192.168.1.201–203` | Debian guests | Static node addresses on the KVM bridge. |
| `192.168.1.210` | MetalLB | One speaker advertises the address on the LAN. The LoadBalancer Service forwards HTTPS to Traefik. |

Separating addresses lets MetalLB move the application entry point independently of the control plane. Traefik terminates TLS using a cert-manager certificate. The Gateway accepts routes from the application namespace. The [route and network policy](../gitops/edge/lab/route.yaml) restrict the public path and permit traffic from the gateway pods.

## Cache and database

```mermaid
sequenceDiagram
    participant C as Client
    participant A as GeoIP API
    participant P as PostgreSQL writer
    participant D as Local country database
    C->>A: GET /v1/geoip with a public IP
    A->>P: Read matching IP, dataset version and expiry
    alt Valid row
        P-->>A: Country code
        A-->>C: 200 HIT
    else Missing or expired row
        A->>D: Resolve country
        D-->>A: Country code
        A->>P: Upsert country and expiry
        alt Write succeeds
            A-->>C: 200 MISS
        else Write fails
            A-->>C: 200 BYPASS
        end
    else Read fails
        A->>D: Resolve locally
        D-->>A: Country code
        A-->>C: 200 BYPASS
    end
```

The diagram follows successful country resolutions in the default offline lookup mode. The lab release enables the external provider on cache misses, with local fallback. Changing modes changes the cache version, so previous entries will miss. Invalid, private and unmapped addresses follow the [API error contract](../app/README.md#runtime-contract).

The cache key uses PostgreSQL `inet`. Reads require a matching dataset version and an unexpired row. The default TTL is seven days. Writes reclaim small batches of expired rows. Expiration controls reuse, so an idle cache can still contain old IP addresses.

The API connects to `geoip-db-rw` using verified TLS and a restricted runtime role. The pre-install and pre-upgrade migration Job uses the database owner in the database namespace. The API container runs as UID 65532 with a read-only root filesystem.

### Durability and capacity

Each node contributes a 30 GiB disk to its own guest volume group. OpenEBS allocates thick local volumes after scheduling. The `Retain` policy leaves released data for manual recovery.

| Consumer | Claims | Requested total |
|---|---:|---:|
| PostgreSQL | 3 × 10 GiB | 30 GiB |
| Prometheus | 2 × 10 GiB | 20 GiB |
| Alertmanager | 3 × 1 GiB | 3 GiB |
| Grafana | 1 × 1 GiB | 1 GiB |

These 54 GiB are spread across three independent 30 GiB pools. Free capacity on another node cannot satisfy a local allocation. PostgreSQL uses required hostname anti-affinity and requires one of two synchronous standbys to acknowledge commits. Losing both standbys can block writes. A local volume remains tied to its node even during a failover.

## Release path

```mermaid
flowchart TD
    Tag["Reviewed commit · geoip-vX.Y.Z tag"] --> Checks["Lint, unit, PostgreSQL integration and security checks"]
    Checks --> Build["Build once · migration and cache smoke test · Trivy"]
    Build --> Registry["Publish tested image to GHCR"]
    Registry --> PR["Propose digest change in release.yaml"]
    PR --> Review{"Human review"}
    Review -->|Reject| Close["Close PR · current release stays active"]
    Review -->|Merge| Git["main"]
    Git --> Flux["Flux source and kustomize controllers"]
    Flux --> Helm["Helm controller"]
    Helm --> Migrate["Run pending migrations"]
    Migrate --> Roll["Rolling update · 2 API replicas"]
    Roll --> Smoke["Helm test · repeat lookup must hit cache"]
```

The [workflow](../.github/workflows/geoip.yml) checks application changes on pull requests and pushes to main. Publication and promotion require a matching release tag. The promotion job proposes the pushed digest and stops before merge. Enforcing independent approval requires repository branch rules. GitHub Actions holds no cluster credentials.

The [application release](../gitops/clusters/lab/release.yaml) pins an immutable image digest. The chart uses `ChartVersion` reconciliation, so chart edits also require a chart version bump. The [edge overlay](../gitops/edge/lab) has a separate reconciliation path. Review [release recovery](geoip.md#delivery) before reverting a digest because Helm rollback does not undo a database migration.

## Observation and notification

```mermaid
flowchart TD
    Targets["Nodes, workloads, database and API"]
    Targets -->|Scraped by| P1["Prometheus A"]
    Targets -->|Scraped by| P2["Prometheus B"]
    P1 --> S1["Thanos sidecar A"]
    P2 --> S2["Thanos sidecar B"]
    S1 --> Q["Thanos Query · 2 replicas"]
    S2 --> Q
    Q --> G["Grafana · deduplicated queries"]
    P1 --> AM["Alertmanager · 3 peers"]
    P2 --> AM
    AM -->|SMTP with STARTTLS| Mail["Firing and resolved email"]
```

Both Prometheus replicas evaluate rules independently. Thanos Query deduplicates results using the replica label. Alert delivery bypasses the query layer. A Grafana outage therefore has a different impact from a scrape failure.

| Symptom | First check | Operational implication |
|---|---|---|
| HTTP 200 with frequent `BYPASS` | Cache outcomes, read/write errors and database primary | The local database can still answer lookups while PostgreSQL is impaired. |
| HTTPS fails but pods are ready | Address advertisement, Gateway conditions, certificate and route | A healthy pod alone cannot prove LAN reachability. |
| One Prometheus replica is lost | Thanos stores and surviving scrape targets | History unique to an unavailable disk cannot be queried until recovery. |
| A node is permanently lost | etcd quorum, database members and local PV placement | Recover or replace the affected replica and capacity. Validate health before further maintenance. |

These are expected failure behaviors. The [verification guide](verification.md) separates observed checks from failure drills and recovery work that remains untested.
