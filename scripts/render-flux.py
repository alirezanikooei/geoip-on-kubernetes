"""Render a dedicated, namespace-scoped Flux installation for the RKE2 lab."""
import hashlib
from pathlib import Path
import subprocess
import tarfile
import tempfile

import yaml

VERSION = "2.10.2"
ARCHIVE = "bb8d4e122bbd22224ecbbd519e0ef65d74e2468410f4293ad56926d1db769544"
BINARY = "6f34483d0ccdcee2e8dbc41711bbf4797f9dc9bc010ed71b57753fb9c0a58a2a"
IMAGES = {
    "source-controller:v1.10.3": "95176e94eee32d5b341b68be50c593ba43ce4952ae1d106bfb3678a11b5d5fa8",
    "kustomize-controller:v1.10.3": "2df270a6b7fcb10c0a09982d04436ff2c75d4ea02f5e91ba78d6d6cf81e79c68",
    "helm-controller:v1.7.3": "baf945ad2f092b516689f6881eeae30153ece4793fb46bf5a629da355a7a784b",
}
cli = Path(".cache/bin/flux")
cli.parent.mkdir(parents=True, exist_ok=True)
if not cli.exists() or hashlib.sha256(cli.read_bytes()).hexdigest() != BINARY:
    with tempfile.TemporaryDirectory(dir=cli.parent) as tmp:
        archive = Path(tmp) / "flux.tar.gz"
        subprocess.run(["curl", "-fsSL", "--retry", "3", "-o", archive,
                        f"https://github.com/fluxcd/flux2/releases/download/v{VERSION}/flux_{VERSION}_linux_amd64.tar.gz"], check=True)
        if hashlib.sha256(archive.read_bytes()).hexdigest() != ARCHIVE:
            raise SystemExit("Flux archive checksum mismatch")
        with tarfile.open(archive) as tar:
            data = tar.extractfile("flux").read()
        if hashlib.sha256(data).hexdigest() != BINARY:
            raise SystemExit("Flux binary checksum mismatch")
        binary = Path(tmp) / "flux"
        binary.write_bytes(data)
        binary.chmod(0o755)
        binary.replace(cli)

manifest = subprocess.check_output([
    cli, "install", "--export", "--watch-all-namespaces=false",
    "--components=source-controller,kustomize-controller,helm-controller",
])
resources = []
seen = set()
for obj in yaml.safe_load_all(manifest):
    if obj["kind"] == "ClusterRoleBinding":
        if obj["roleRef"]["name"] == "cluster-admin":
            continue
        if obj["roleRef"]["name"] != "crd-controller-flux-system":
            raise SystemExit("Unexpected Flux binding")
        obj["kind"] = "RoleBinding"
        obj["metadata"]["namespace"] = "flux-system"
    if obj["kind"] == "Deployment":
        obj["spec"]["progressDeadlineSeconds"] = 1800
        pod = obj["spec"]["template"]["spec"]
        pod.setdefault("nodeSelector", {})["kubernetes.io/arch"] = "amd64"
        container = pod["containers"][0]
        tag = container["image"].removeprefix("ghcr.io/fluxcd/")
        container["image"] += "@sha256:" + IMAGES[tag]
        seen.add(tag)
    resources.append(obj)
if seen != set(IMAGES):
    raise SystemExit("Unexpected Flux controller set")
Path(".cache/flux.yaml").write_text(yaml.safe_dump_all(resources, sort_keys=False))
