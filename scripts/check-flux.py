"""Check the release handoff using the actual Flux overlay and Helm values."""
import os
import subprocess

import yaml

overlay = subprocess.check_output([
    ".cache/bin/flux", "build", "kustomization", "lab-applications", "--dry-run",
    "--path", "gitops/clusters/lab", "--kustomization-file", "kubernetes/flux/sync.yaml",
])
release, = [obj for obj in yaml.safe_load_all(overlay) if obj]
spec = release["spec"]
if (release["kind"], release["metadata"]["namespace"], spec["releaseName"],
    spec["targetNamespace"], spec["storageNamespace"]) != (
        "HelmRelease", "flux-system", "geoip-api", "geoip", "geoip"):
    raise SystemExit("Unexpected Helm release identity")
chart = spec["chart"]["spec"]["chart"]
render = subprocess.check_output([
    os.environ["GEOIP_HELM"], "template", spec["releaseName"], chart,
    "-n", spec["targetNamespace"], "--is-upgrade", "-f", "-",
], input=yaml.safe_dump(spec["values"]).encode())
objects = list(yaml.safe_load_all(render))
hooks = {obj["metadata"].get("annotations", {}).get("helm.sh/hook")
         for obj in objects}
if not {"pre-install,pre-upgrade", "test"} <= hooks:
    raise SystemExit("Missing migration or smoke hook")
deployment, = [obj["spec"] for obj in objects if obj["kind"] == "Deployment"]
if deployment["replicas"] != spec["values"]["replicas"]:
    raise SystemExit("Replica override missing")
if not deployment["template"]["spec"]["containers"][0]["image"].endswith(
        "@" + spec["values"]["image"]["digest"]):
    raise SystemExit("Image override missing")
