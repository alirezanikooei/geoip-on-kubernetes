#!/usr/bin/env python3
"""Read Terraform state outputs as an Ansible dynamic inventory."""
import json
import os
import subprocess
from pathlib import Path

root = Path(__file__).resolve().parents[1]
nodes = json.loads(subprocess.check_output(
    ["terraform", "output", "-json", "nodes"],
    cwd=root / "terraform/environments" / os.environ.get("SRE_ENV", "lab"),
))
if not nodes:
    raise SystemExit("No Terraform nodes found")
print(json.dumps({
    "guests": {"hosts": list(nodes)},
    "_meta": {"hostvars": {
        name: {"ansible_host": node["ssh_host"], "ansible_user": node["ssh_user"]}
        for name, node in nodes.items()
    }},
}))
