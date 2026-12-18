#!/usr/bin/env python3
"""Stream pinned archives from an installed guest, without staging files there."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

import yaml

root = Path(__file__).resolve().parents[1]
settings = yaml.safe_load((root / "ansible/roles/rke2/defaults/main.yml").read_text())
cache = root / ".cache/rke2" / settings["rke2_version"]
cache.mkdir(mode=0o700, parents=True, exist_ok=True)
hosts = json.loads(subprocess.check_output([str(root / "scripts/guest-inventory.py"), "--list"]))["_meta"]["hostvars"]
name = os.environ.get("RKE2_CACHE_NODE") or sorted(hosts)[0]
host = hosts[name]
target = f"{host['ansible_user']}@{host['ansible_host']}"
for artifact in settings["rke2_artifacts"]:
    dest = cache / artifact["file"]
    if dest.exists():
        with dest.open("rb") as f:
            if hashlib.file_digest(f, "sha256").hexdigest() == artifact["sha"]:
                print("Verified cached", dest.name)
                continue
    source = artifact["dest"].replace("{{ rke2_version }}", settings["rke2_version"]).replace("{{ rke2_data }}", settings["rke2_data"])
    print(f"Fetching {dest.name} from {name}", flush=True)
    with tempfile.TemporaryDirectory(dir=cache) as tmp:
        staged = Path(tmp) / dest.name
        with staged.open("wb") as f:
            subprocess.run(["ssh", "-T", "-oBatchMode=yes", "-oStrictHostKeyChecking=yes", target, "sudo", "-n", "cat", "--", source], stdout=f, check=True)
        with staged.open("rb") as f:
            if hashlib.file_digest(f, "sha256").hexdigest() != artifact["sha"]:
                raise SystemExit(f"SHA-256 mismatch: {dest.name}")
        staged.replace(dest)
        print("Verified", dest, flush=True)
