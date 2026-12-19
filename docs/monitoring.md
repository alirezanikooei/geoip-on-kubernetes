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

Verification waits for workloads, bound claims, Grafana DB health,
Prometheus samples from all nodes, the storage alert, active Alertmanager
discovery and healthy targets. It does not test external delivery.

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

Prometheus uses a 10 GiB local PVC with seven days or 8 GB retention,
whichever is reached first. Alertmanager and Grafana each use 1 GiB.
Each has one replica. Losing a node can interrupt the associated service.
Retain preserves released volumes. Review them before reinstalling.

RKE2 exposes etcd, scheduler, controller manager and kube-proxy metrics on
loopback only in this lab. Their monitors and rule groups are disabled.
API server, CoreDNS, kubelet, node exporter and kube-state-metrics are
enabled. No admin UI is exposed through Ingress or NodePort.
The chart's default null receiver discards notifications. Configure
a receiver and test firing and resolution before relying on paging.
