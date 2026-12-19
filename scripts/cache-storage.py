from pathlib import Path
from oci_cache import fetch, build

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


fetch('https://raw.githubusercontent.com/openebs/lvm-localpv/gh-pages/' + chart,
      cache / chart, 'ab079a4944d4e32315cd3063f0955a5fb135c02542f517bc06295137aefcb350')
build(cache, images, 'openebs.tar')
