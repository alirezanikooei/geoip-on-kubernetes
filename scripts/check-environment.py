"""Validate shared inputs before running Terraform or writing to a hypervisor."""
import ipaddress
import json
import os
from pathlib import Path
import re


def require(condition, message):
    if not condition:
        raise ValueError(message)


def validate(site):
    for key in ("hypervisor", "vg", "pool", "bridge"):
        require(re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_.-]*", site[key]), key)
    for key in ("guest_user", "ansible_user"):
        require(re.fullmatch(r"[a-z_][a-z0-9_-]*", site[key]), key)
    image = site["image"]
    require(re.fullmatch(r"https://[^\s]+/[\w.-]+\.qcow2", image["url"]), "image URL")
    require(re.fullmatch(r"[a-f0-9]{128}", image["sha512"]), "SHA-512")
    require(re.fullmatch(r"(/[a-zA-Z0-9_-]+)+", image["cache"]), "cache mount")
    require(re.fullmatch(r"/var/lib/libvirt/images/[\w-]+", site["seed_dir"]), "seed directory")
    gateway = ipaddress.IPv4Address(site["gateway"])
    subnet = ipaddress.IPv4Network(f"{gateway}/{site['prefix']}", strict=False)
    reserved = {subnet.network_address, subnet.broadcast_address}
    require(gateway not in reserved, "invalid gateway")
    reserved.add(gateway)
    require(isinstance(site["dns"], list) and site["dns"], "DNS list")
    for server in site["dns"]:
        ipaddress.IPv4Address(server)
    require(type(site["data_disk_gib"]) is int and site["data_disk_gib"] > 0, "data_disk_gib")
    require(not set(site["nodes"]).intersection(n+"-data" for n in site["nodes"]), "disk name collision")
    macs = set()
    require(site["nodes"], "at least one node required")
    for name, node in site["nodes"].items():
        require(re.fullmatch(r"[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?", name), name)
        for key in ("vcpu", "memory_mib", "disk_gib"):
            require(type(node[key]) is int and node[key] > 0, f"{name} invalid {key}")
        ip = ipaddress.IPv4Address(node["ip"])
        require(ip in subnet and ip not in reserved, f"{name} invalid or duplicate IP")
        reserved.add(ip)
        mac = node["mac"]
        require(re.fullmatch(r"52:54:00(:[a-f0-9]{2}){3}", mac) and mac not in macs,
                f"{name} invalid or duplicate MAC")
        macs.add(mac)


if __name__ == "__main__":
    env = os.environ.get("SRE_ENV", "lab")
    require(re.fullmatch(r"[a-zA-Z0-9_-]+", env), "invalid SRE_ENV")
    config = Path(__file__).resolve().parents[1] / "terraform/environments" / env / "environment.json"
    try:
        site = json.loads(config.read_text())
        validate(site)
    except (OSError, KeyError, TypeError, ValueError) as error:
        raise SystemExit(f"Invalid {config}: {error}") from error
    print(f"{env} -> {site['hypervisor']} ({len(site['nodes'])} VMs)")
