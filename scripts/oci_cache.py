"""Build a digest-verified linux/amd64 OCI archive for RKE2 containerd."""
import concurrent.futures
import hashlib
from functools import partial
import json
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile

def valid(path, digest):
    if not path.exists():
        return False
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest() == digest


def fetch(url, path, digest):
    if valid(path, digest):
        return
    headers = []
    if url.startswith('https://ghcr.io/v2/'):
        repo = url.split('/v2/')[1].rsplit('/', 2)[0]
        token = subprocess.check_output(['curl','-fsSL','--retry','3','--max-time','30',
            f'https://ghcr.io/token?service=ghcr.io&scope=repository:{repo}:pull'])
        headers = ['-H', 'Authorization: Bearer ' + json.loads(token)['token']]
    with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
        staged = Path(tmp) / 'download'
        subprocess.run(['curl', '-fsSL', '--proto', '=https', '--retry', '3',
                        '--max-time', '150', '-H', 'Accept: application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json',
                        *headers, '-o', str(staged), url], check=True)
        if not valid(staged, digest):
            raise ValueError(f'Checksum failed for {url}')
        staged.replace(path)


def download(entry, blobs):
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


def build(cache, images, archive_name):
    layout = cache / 'oci'
    blobs = layout / 'blobs/sha256'
    blobs.mkdir(parents=True, exist_ok=True)
    with concurrent.futures.ThreadPoolExecutor(5) as pool:
        manifests = list(pool.map(partial(download, blobs=blobs), images.items()))
    (layout / 'oci-layout').write_text('{"imageLayoutVersion":"1.0.0"}')
    (layout / 'index.json').write_text(json.dumps(dict(schemaVersion=2, manifests=manifests)))
    with tarfile.open(cache / 'images.tmp', 'w') as archive:
        verified = set(images.values())
        for digest in images.values():
            manifest = json.loads((blobs / digest).read_text())
            verified.update(x['digest'][7:] for x in [manifest['config'], *manifest['layers']])
        for name in ['index.json', 'oci-layout'] + ['blobs/sha256/' + d for d in sorted(verified)]:
            archive.add(layout / name, arcname=name)
    (cache / 'images.tmp').replace(cache / archive_name)
