"""Build a digest-verified linux/amd64 OCI archive for RKE2 containerd."""
import concurrent.futures
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile

cache = Path(__file__).resolve().parents[1] / '.cache/storage'
cache.mkdir(parents=True, exist_ok=True)
chart = 'lvm-localpv-1.10.1.tgz'
images = {
    'docker.io/openebs/lvm-driver:1.10.1': 'ae4b9e0b57c64e35fc8f742496420bc8f9d3aadd990e1a0e19b4083fafdd6639',
    'registry.k8s.io/sig-storage/csi-node-driver-registrar:v2.13.0': '8e66117d3b5e336901fc2ff508b3eb6105f8cf3b70f631e8102441e9562c8875',
    'registry.k8s.io/sig-storage/csi-provisioner:v6.1.0': '6b5a502366ecd4ed81bcdc768699fe431ab70437324f5a7883e9f49a5d640863',
    'registry.k8s.io/sig-storage/csi-resizer:v2.0.0': '25b17c4f84b0ab061da6397caf407c7251a571df5c4071e4917942684c61689a',
    'registry.k8s.io/sig-storage/csi-snapshotter:v8.2.0': '339a83a86e6e1eead14413fe494b43de8bc48243d146c2810b39dd741d26ca6a',
}


def valid(path, digest):
    if not path.exists():
        return False
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest() == digest


def fetch(url, path, digest):
    if valid(path, digest):
        return
    with tempfile.TemporaryDirectory(dir=cache) as tmp:
        staged = Path(tmp) / 'download'
        subprocess.run(['curl', '-fsSL', '--proto', '=https', '--retry', '3',
                        '--max-time', '150', '-H', 'Accept: application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json',
                        '-o', str(staged), url], check=True)
        if not valid(staged, digest):
            raise ValueError(f'Checksum failed for {url}')
        staged.replace(path)


def download(entry):
    name, digest = entry
    print(name, flush=True)
    registry, repo = name.split('/', 1)
    if registry == 'docker.io':
        registry = os.environ.get('STORAGE_DOCKER_MIRROR', 'docker.arvancloud.ir')
    base = f"https://{registry}/v2/{repo.split(':')[0]}"
    path = blobs / digest
    fetch(f'{base}/manifests/sha256:{digest}', path, digest)
    manifest = json.loads(path.read_text())
    for item in [manifest['config'], *manifest['layers']]:
        sha = item['digest'].split(':')[1]
        fetch(f"{base}/blobs/{item['digest']}", blobs / sha, sha)
    return dict(mediaType=manifest['mediaType'], digest='sha256:' + digest, size=path.stat().st_size,
                platform=dict(os='linux', architecture='amd64'),
                annotations={'io.containerd.image.name': name, 'org.opencontainers.image.ref.name': name})


fetch('https://raw.githubusercontent.com/openebs/lvm-localpv/gh-pages/' + chart,
      cache / chart, 'ab079a4944d4e32315cd3063f0955a5fb135c02542f517bc06295137aefcb350')
layout = cache / 'oci'
blobs = layout / 'blobs/sha256'
blobs.mkdir(parents=True, exist_ok=True)
with concurrent.futures.ThreadPoolExecutor(5) as pool:
    manifests = list(pool.map(download, images.items()))
(layout / 'oci-layout').write_text('{"imageLayoutVersion":"1.0.0"}')
(layout / 'index.json').write_text(json.dumps(dict(schemaVersion=2, manifests=manifests)))
with tarfile.open(cache / 'images.tmp', 'w') as archive:
    verified = set(images.values())
    for digest in images.values():
        manifest = json.loads((blobs / digest).read_text())
        verified.update(x['digest'][7:] for x in [manifest['config'], *manifest['layers']])
    for name in ['index.json', 'oci-layout'] + ['blobs/sha256/' + d for d in sorted(verified)]:
        archive.add(layout / name, arcname=name)
(cache / 'images.tmp').replace(cache / 'openebs.tar')
