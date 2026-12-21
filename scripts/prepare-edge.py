"""Verify the exact bundles passed to the RKE2 Helm controller and render locally."""
import base64
import hashlib
import ipaddress
import json
import os
from pathlib import Path
import subprocess
import tempfile

import yaml

cache = Path(".cache/edge")
cache.mkdir(parents=True, exist_ok=True)
edge = Path("kubernetes/edge")
charts = {
    "metallb": ("metallb-system", "https://github.com/metallb/metallb/releases/download/metallb-chart-0.16.2/metallb-0.16.2.tgz",
                "96667a810bdf9b9d1e6d320af16a4e66c63ba56301bc21005e645cd7a1c298a4"),
    "cert-manager": ("cert-manager", "https://charts.jetstack.io/charts/cert-manager-v1.22.0.tgz",
                     "32282a777ad6a5719960dc9792877520bfa209dd5344e27f642860f28bd19301"),
    "traefik": ("edge-system", "https://traefik.github.io/charts/traefik/traefik-43.3.1.tgz",
                "dab046af32b64911ab9be7f5406aefef7547f6a47b226362967c56577a9d4142"),
}


def fetch(name, url, checksum):
    path = cache / name
    if not path.exists() or hashlib.sha256(path.read_bytes()).hexdigest() != checksum:
        with tempfile.TemporaryDirectory(dir=cache) as tmp:
            download = Path(tmp) / name
            subprocess.run(["curl", "-fsSL", "--retry", "3", "-o", download, url], check=True)
            if hashlib.sha256(download.read_bytes()).hexdigest() != checksum:
                raise SystemExit(f"Checksum mismatch for {name}")
            download.replace(path)
    return path


env = os.environ.get("SRE_ENV", "lab")
cluster = yaml.safe_load(Path(f"terraform/environments/{env}/cluster.yml").read_text())
vip = ipaddress.IPv4Address(cluster["edge_vip"])
site = json.loads(Path(f"terraform/environments/{env}/environment.json").read_text())
lan = ipaddress.IPv4Network(f"{site['gateway']}/{site['prefix']}", strict=False)
if vip not in lan or vip in (lan.network_address, lan.broadcast_address, ipaddress.IPv4Address(site["gateway"])):
    raise SystemExit("Edge VIP must be a usable non-router address on the guest LAN")
if str(vip) == cluster["api_vip"] or any(vip in ipaddress.ip_network(cluster[k]) for k in ("pod_cidr", "service_cidr")):
    raise SystemExit("Edge VIP overlaps a reserved address")
fetch("gateway.yaml", "https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.7.0/standard-install.yaml",
      "4e2602c4cbe1afbc394d86f4ac6522e1a5263b01133bba1e40a6d1a549e753a1")
for name, (namespace, url, checksum) in charts.items():
    archive = fetch(name + ".tgz", url, checksum)
    values = edge / (name + ".yaml")
    rendered = subprocess.check_output([os.environ["GEOIP_HELM"], "template", name, archive,
                                        "--namespace", namespace, "--kube-version", "1.35.11", "-f", values])
    objects = [o for o in yaml.safe_load_all(rendered) if o]
    for obj in objects:
        if obj["kind"] in ("Deployment", "DaemonSet", "Job"):
            for container in obj["spec"]["template"]["spec"]["containers"]:
                if "@sha256:" not in container["image"]:
                    raise SystemExit(f"Unpinned container in {name}")
    if name == "traefik":
        svc, = [o["spec"] for o in objects if o["kind"] == "Service" and o["metadata"]["name"] == name]
        assert [p["port"] for p in svc["ports"]] == [443] and not svc["allocateLoadBalancerNodePorts"]
        assert any(o["kind"] == "GatewayClass" for o in objects)
        gateway = yaml.safe_load((edge / "gateway.yaml").read_text())
        listener, = gateway["spec"]["listeners"]
        assert listener["protocol"] == "HTTPS"
        deployment, = [o["spec"] for o in objects if o["kind"] == "Deployment"]
        pod = deployment["template"]
        ports = pod["spec"]["containers"][0]["ports"]
        assert any(p["name"] == svc["ports"][0]["targetPort"] and p["containerPort"] == listener["port"] for p in ports)
        route, policy = yaml.safe_load_all(Path("gitops/edge/lab/route.yaml").read_text())
        assert route["spec"]["hostnames"] == [listener["hostname"]]
        assert route["spec"]["parentRefs"][0]["sectionName"] == listener["name"]
        assert route["spec"]["rules"][0]["matches"] == [{"path": {"type": "Exact", "value": "/v1/geoip"}, "method": "GET"}]
        labels = policy["spec"]["ingress"][0]["from"][0]["podSelector"]["matchLabels"]
        assert labels.items() <= pod["metadata"]["labels"].items()
        leaf, = [o for o in yaml.safe_load_all((edge / "issuer.yaml").read_text())
                 if o["kind"] == "Certificate" and o["spec"]["secretName"] == listener["tls"]["certificateRefs"][0]["name"]]
        assert listener["hostname"] in leaf["spec"]["dnsNames"]
    chart = dict(apiVersion="helm.cattle.io/v1", kind="HelmChart",
                 metadata=dict(name=name, namespace="kube-system"),
                 spec=dict(chart=name, chartContent=base64.b64encode(archive.read_bytes()).decode(),
                           createNamespace=True, targetNamespace=namespace, failurePolicy="abort",
                           timeout="20m", valuesContent=values.read_text()))
    (cache / (name + ".yaml")).write_text(yaml.safe_dump(chart))
    print(name, "verified and rendered")
