"""Cache the pinned upstream chart and all runtime images for Linux amd64."""
import gzip
import json
import tarfile
from pathlib import Path
from oci_cache import build, fetch

root = Path(__file__).resolve().parents[1]
cache = root / '.cache/monitoring'
cache.mkdir(parents=True, exist_ok=True)
release = 'kube-prometheus-stack-96.8.2'
fetch(f'https://github.com/prometheus-community/helm-charts/releases/download/{release}/{release}.tgz',
      cache / 'chart.tgz', '7deea6f87f8ee46ffb09151223c1d85072df0b000cfb7c1a39a6539be69f4a91')
build(cache, json.loads((root / 'kubernetes/monitoring/images.json').read_text()), 'monitoring.tar')

# Keep both the HelmChart and Helm release below Kubernetes object limits.
# Archive only the chart content needed after standalone CRD installation.
with tarfile.open(cache / 'chart.tgz') as source, open(cache / 'stack.tgz', 'wb') as out:
    with gzip.GzipFile(filename='', fileobj=out, mode='wb', mtime=0) as compressed:
        with tarfile.open(fileobj=compressed, mode='w') as package:
            definitions = []
            for entry in source:
                if not entry.isfile():
                    continue
                stream = source.extractfile(entry)
                if '/charts/crds/crds/' in entry.name:
                    definitions.append(stream.read())
                elif '/charts/crds/files/' not in entry.name:
                    package.addfile(entry, stream)
if not definitions or (cache / 'stack.tgz').stat().st_size > 700000:
    raise ValueError('Check CRD packaging and HelmChart size')
(cache / 'crds.yaml').write_bytes(b'\n---\n'.join(definitions))
