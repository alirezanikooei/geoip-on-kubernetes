# Kubernetes monitoring

Ansible uses SSH and the server's RKE2 kubeconfig. The workstation needs
Python, Ansible and the existing Terraform inventory. No local
admin kubeconfig or Helm CLI is needed to deploy.

## Installation

From the repository root, use a direct SSH route to the guests or, for this
lab when off the LAN, set the following for guest targets only.

```sh
export ANSIBLE_SSH_COMMON_ARGS='-o ProxyJump=root@bazinga'
make monitoring-check
make monitoring
make verify-monitoring
unset ANSIBLE_SSH_COMMON_ARGS
```

Unset the jump before tasks targeting the hypervisor itself.
The check validates configuration and playbook syntax. Ansible submits a
HelmChart with a repository URL, release version and values. The RKE2
Helm job downloads the upstream chart from GitHub Releases and installs
the chart's CRDs on first install. Cluster DNS and outbound HTTPS must
reach prometheus-community.github.io, GitHub and release asset hosts.
Review upstream CRD migration instructions before upgrading. Never
delete monitoring CRDs to troubleshoot a release.

The kubelet asks containerd to pull images on demand. The existing RKE2
Docker Hub mirror serves Grafana. The webhook job uses GHCR. This lab
uses third-party quay.dockerproxy.net and k8s.dockerproxy.net for blocked
registries, only in chart values. No registry credentials are sent to
these public mirrors. All runtime images are pinned to Linux amd64
manifest digests. Check the rendered images including the config reloader
when changing chart versions. For production use approved registry hosts
in values.yaml and retain verified digests.

## HA rollout and checks

Use the same commands above to upgrade the existing release in place.
Do not uninstall the chart or remove PVCs. The Helm job upgrades the release
and the Prometheus Operator reconciles the StatefulSets asynchronously.
The first upgrade can briefly interrupt queries and alerting. Keep all
three VMs healthy during rollout. It needs 12 GiB of additional local
capacity and a free Alertmanager slot on each node. A new Prometheus
replica begins with empty history.

Each Prometheus scrapes all targets and evaluates rules. Each Thanos
sidecar exposes its local Prometheus through the StoreAPI. Both Query
pods use DNS SRV discovery via the headless service in cluster.local.
Grafana keeps its prometheus datasource UID and queries the internal
thanos-query service. The replica label is prometheus_replica.
Alert delivery goes directly from each Prometheus to all Alertmanagers.

Verification checks placement on different nodes, three healthy peers
per Alertmanager, discovery from both Prometheus instances, the Grafana
database, claims, targets, samples and the custom rule. Each Query pod
must return six kube_node_info series with deduplication disabled and
three when enabled. This does not simulate node failure or test paging.

From a server as root inspect discovery and placement with

```sh
kubectl -n monitoring get pods,pvc,pdb -o wide
kubectl -n monitoring get endpointslices -l kubernetes.io/service-name=monitoring-kube-prometheus-thanos-discovery
kubectl -n monitoring logs deploy/thanos-query --tail=40
```

## Access and troubleshooting

From the workstation, forward the guest loopback port to localhost.
Drop the jump argument when directly connected.

```sh
ssh -J root@bazinga -L 127.0.0.1:3000:127.0.0.1:3000 debian@192.168.1.201
```

Inside that SSH session run the following. Keep the password private.

```sh
sudo -i
kubectl -n monitoring get secret monitoring-grafana -o jsonpath='{.data.admin-password}' | base64 -d
echo
kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80
```

Open http://127.0.0.1:3000 with user admin. Search for SRE / Local storage
and the built-in Kubernetes dashboards. Stop forwarding with Ctrl+C.
Use these read-only diagnostics on a server as root.

```sh
kubectl -n kube-system describe helmchart monitoring
kubectl -n kube-system logs job/helm-install-monitoring
kubectl -n monitoring get pods,pvc,svc -o wide
kubectl -n monitoring get events --sort-by=.lastTimestamp
kubectl -n monitoring get prometheusrules,servicemonitors
```

## Operating boundaries

Each Prometheus uses a separate 10 GiB local PVC with seven days or
8 GB retention. Each of three Alertmanagers uses 1 GiB. Grafana remains
a single SQLite instance with 1 GiB. It does not use the application database.
The six claims total 24 GiB. Retain preserves released volumes.
No object storage or historical backfill is configured. A failed node's
disk stays local. Earlier samples unique to that disk become unavailable.
All VMs share one physical host and NVMe. Disruption budgets limit
voluntary evictions, not outages or direct deletions. Hard anti-affinity
requires distinct nodes for replicas of the same component.

RKE2 exposes etcd, scheduler, controller manager and kube-proxy metrics on
loopback only in this lab. Their monitors and rule groups are disabled.
API server, CoreDNS, kubelet, node exporter and kube-state-metrics are
enabled. No admin UI is exposed through Ingress or NodePort.
The initial null receiver discards notifications. Configure
a receiver and test firing and resolution before relying on paging.

See [alert routing and notification tests](alerting.md) for email activation and synthetic verification.

## GeoIP API

Run `make test-rules`, `make monitoring`, then `make verify-monitoring`.
Ansible provisions [SRE / GeoIP API](../kubernetes/monitoring/geoip.json) via
the Grafana sidecar. Open [/d/sre-geoip](http://127.0.0.1:3000/d/sre-geoip)
through the tunnel above. Verify the dashboard visually after provisioning.
The automated check validates the ConfigMap, runs the panel queries through
Thanos and checks the rules on both Prometheus instances.

Rates and quantiles use rolling five-minute windows. The Go client creates
labelled series on first use. Empty error or lookup-source panels are expected
until the corresponding events occur. Idle periods have no meaningful latency
or hit ratio. To demonstrate cache traffic, run the following on an RKE2
server as root. This can populate the cache. Use a second shell for the loop.

```sh
kubectl -n geoip port-forward svc/geoip-api 8080:80
```

```sh
for i in $(seq 1 45); do
  curl -fsS -D - -o /dev/null 'http://127.0.0.1:8080/v1/geoip?ip=8.8.8.8' | grep -i '^x-cache'
  sleep 2
done
```

Allow two 30-second scrapes before interpreting rates. Port forwarding targets
one pod. These are starting thresholds for the lab, to tune against traffic.

| Alert | Five-minute window | Sustained for | Severity |
| --- | --- | --- | --- |
| GeoIPHighErrorRate | >5% 5xx among at least 20 requests | 5m | critical |
| GeoIPHighLatency | P95 >500 ms with at least 20 requests | 10m | warning |
| GeoIPCacheBypass | >10% bypass among at least 10 cache outcomes | 5m | warning |

The minimum volumes apply to estimated increases across replicas. A normal
cache miss is distinct from a bypass caused by a database failure. Check
read/write error rates and CNPG status on bypass. Existing TargetDown and
KubeDeploymentReplicasMismatch cover scrape failures and replica shortages.
The existing Alertmanager email routes handle both severities.
