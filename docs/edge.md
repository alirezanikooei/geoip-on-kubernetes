# GeoIP over HTTPS on the lab LAN

Run after Flux and the GeoIP API are healthy. Reserve the address outside
DHCP before deployment. The lab uses 192.168.1.210 from
[cluster.yml](../terraform/environments/lab/cluster.yml). Keepalived retains
192.168.1.200 for the Kubernetes API and RKE2 supervisor. No VM changes or
Terraform apply are required.

```text
LAN client → MetalLB VIP :443 → Traefik :8443 → geoip-api :80 → API pods :8080
```

MetalLB announces one dedicated /32 over ARP. One speaker owns the address
at a time. Kubernetes can forward traffic to either gateway replica. The
pool requires an explicit request and is restricted to the Traefik Service.
Two Traefik pods run on different nodes. The Service exposes only TCP 443
without NodePorts. TLS terminates at the gateway. The internal HTTP hop is
restricted by NetworkPolicy. This lab endpoint has no user authentication
or public DNS. Keep it on a trusted network.

## Deploy and verify

Use the repository root and the same SSH setup as monitoring. The guest
nodes must share a layer 2 LAN with the hypervisor. Allow MetalLB memberlist
TCP and UDP 7946 between nodes. The lab uses kube-proxy in iptables mode.
For IPVS, review MetalLB's strict ARP requirement before installing.
These playbooks assume dedicated, previously unused chart names and no
other owner of the Gateway API definitions.

```sh
make edge-check
git push origin main
make edge
make verify-edge
```

The check downloads checksum-pinned Gateway API definitions and Helm charts
into .cache/edge, renders the charts and builds the Flux overlay. It uses
Helm, PyYAML, curl and the Flux CLI installed by make flux. The image
pins target Linux amd64. Quay images use the configured chart mirror and
Traefik uses the RKE2 Docker Hub endpoint.

Ansible installs the standard Gateway API definitions, then submits the
verified charts to the RKE2 Helm controller. Server-side applies can report
changes on repeat runs. Ansible owns the pool, issuer, certificates, Gateway
and access bindings. The lab-edge Flux Kustomization reconciles the
[route and additive network policy](../gitops/edge/lab/route.yaml) after
lab-applications is healthy. This is separate from the API Helm release.
Removing the route from the overlay prunes it. Restrict changes to main
because route and policy changes affect access to the application.

Verification runs automatically at the end of make edge. It checks the
address, two available gateway replicas, certificate readiness, Gateway
programming and route acceptance. From the hypervisor it verifies the
certificate and hostname, requests 8.8.8.8 (may populate the cache), and
expects 404 for /metrics and /readyz. It saves only the public CA certificate
on the workstation. Test from a LAN workstation without changing DNS:

```sh
curl -i --noproxy '*' --cacert .cache/edge/lab-ca.crt \
  --resolve geoip.lab.test:443:192.168.1.210 \
  'https://geoip.lab.test/v1/geoip?ip=8.8.8.8'
```

Use a private DNS A record for geoip.lab.test to avoid --resolve. Trust the
root only for this lab. The self-signed root and leaf keys stay in Secrets
in edge-system. Restrict access to this namespace, including service accounts
with Secret read permissions. The leaf lasts 90 days and renews 30 days
before expiry. Plan CA rollover and client trust distribution separately.
Use an external PKI for production to isolate signing keys.

## Diagnostics on a control plane server

```sh
kubectl -n kube-system get jobs | grep -E 'metallb|traefik|cert-manager'
kubectl -n metallb-system get pods,ipaddresspools,l2advertisements
kubectl -n cert-manager get pods
kubectl -n edge-system get pods,svc,issuers,certificates,gateways
kubectl -n geoip describe httproute geoip
kubectl -n flux-system describe kustomization lab-edge
```

For pending addresses check the pool selector and Service annotation. For a
timeout with an assigned IP check speaker logs, LAN ARP and duplicate address
use. For a certificate error verify the DNS name and refresh the public CA
with make verify-edge after a cluster rebuild. Do not disable TLS validation.
