import hashlib
import json
from pathlib import Path
root = Path('assets/mascot')
manifest = json.loads((root/'manifesto.json').read_text())
expected = set()
for item in manifest['arquivos']:
    p = root/item['arquivo']
    assert p.is_file() and p.stat().st_size == item['bytes'], p
    assert hashlib.sha256(p.read_bytes()).hexdigest() == item['sha256'], p
    expected.add(p)
assert len(expected) == 30 and expected == set(root.rglob('*.webp'))
assert sum(p.stat().st_size for p in expected) == 1538654
print('30 verified WebP assets, 1538654 bytes')
