"""Compare release candidates with the exact previously approved debug APK."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import zipfile

parser = argparse.ArgumentParser()
parser.add_argument('--baseline', type=Path, required=True)
parser.add_argument('--variant', choices=['universal', 'split'], required=True)
parser.add_argument('--build-tools', type=Path, required=True)
parser.add_argument('--apk-dir', type=Path, required=True)
parser.add_argument('--report', type=Path, required=True)
a = parser.parse_args()

def sha(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()

def run(*cmd):
    return subprocess.check_output([str(x) for x in cmd], text=True, stderr=subprocess.STDOUT)

def assets(apk):
    with zipfile.ZipFile(apk) as z:
        assert z.testzip() is None, f'Corrupt ZIP: {apk}'
        # Project-owned content only, not generated manifests or fonts tree-shaken by Flutter.
        prefix = 'assets/flutter_assets/assets/'
        return {n[len(prefix):]: hashlib.sha256(z.read(n)).hexdigest()
                for n in z.namelist() if n.startswith(prefix) and not n.endswith('/')}

def abis(apk):
    with zipfile.ZipFile(apk) as z:
        names = set(z.namelist())
        return sorted(n.split('/')[1] for n in names if re.fullmatch(r'lib/[^/]+/libflutter\.so', n))

def cert(apk):
    # A successful apksigner exit code is mandatory; do not infer validity from
    # an extracted digest alone. Accommodate build-tools output variants.
    output = run(a.build_tools / 'apksigner', 'verify', '--verbose', '--print-certs', apk)
    digests = []
    for line in output.splitlines():
        match = re.fullmatch(r'\s*(?:V\d+(?:\.\d+)?\s+Signer(?:\s+#?\d+)?\s*:\s*|Signer\s+#?\d+\s+)certificate(?:\s+#?\d+)?\s+SHA-256\s+digest\s*:\s*([0-9a-fA-F:\s]+)\s*', line, re.IGNORECASE)
        if match:
            digest = re.sub(r'[:\s]', '', match.group(1)).lower()
            if re.fullmatch(r'[0-9a-f]{64}', digest):
                digests.append(digest)
    if not digests:
        # APK signing certificates are public metadata, not private keys.
        print(f'apksigner diagnostic for {apk.name}:', flush=True)
        print(output, flush=True)
        raise AssertionError(f'No verified signer SHA-256 fingerprint for {apk.name}')
    return sorted(set(digests))

baseline_assets = assets(a.baseline)
assert baseline_assets and 'data/birth_plan_flow.json' in baseline_assets
baseline_size = a.baseline.stat().st_size
baseline_cert = cert(a.baseline)
baseline_abis = abis(a.baseline)
assert baseline_cert, 'Baseline signing certificate unavailable'
assert baseline_abis, 'Baseline ABI libraries unavailable'
# Only reviewed mascot additions and the explicitly authorized peridural wording may differ.
mascot_root = Path('assets/mascot')
mascot_manifest = json.loads((mascot_root/'manifesto.json').read_text())
expected_assets = dict(baseline_assets)
questionnaire = Path('assets/data/birth_plan_flow.json')
run('python3', 'tools/check_frozen_questionnaire.py')
old = 'Analgesia medicamentosa, se indicada e disponível'.encode('utf-8')
new = 'Analgesia medicamentosa (peridural), se indicada e disponível'.encode('utf-8')
assert hashlib.sha256(questionnaire.read_bytes().replace(new, old, 1)).hexdigest() == baseline_assets['data/birth_plan_flow.json']
expected_assets['data/birth_plan_flow.json'] = sha(questionnaire)
for item in mascot_manifest['arquivos']:
    path = mascot_root/item['arquivo']
    assert sha(path) == item['sha256']
    expected_assets['mascot/'+item['arquivo']] = item['sha256']
expected_assets['mascot/manifesto.json'] = sha(mascot_root/'manifesto.json')
expected = {'app-release.apk': sorted(baseline_abis)} if a.variant == 'universal' else {
    'app-armeabi-v7a-release.apk': ['armeabi-v7a'],
    'app-arm64-v8a-release.apk': ['arm64-v8a'],
    'app-x86_64-release.apk': ['x86_64'],
}
reports = []
for filename, architectures in expected.items():
    apk = a.apk_dir / filename
    assert apk.is_file(), f'Missing {filename}'
    assert assets(apk) == expected_assets, f'Bundled project assets changed beyond approved additions: {filename}'
    assert abis(apk) == architectures, f'Unexpected ABIs: {filename}'
    badging = run(a.build_tools / 'aapt', 'dump', 'badging', apk)
    assert "package: name='br.edu.ufcg.petsaude.petita.homologacao'" in badging
    assert 'application-debuggable' not in badging, f'Debuggable APK: {filename}'
    manifest = run(a.build_tools / 'aapt', 'dump', 'xmltree', apk, 'AndroidManifest.xml')
    for marker in ['android.intent.action.TTS_SERVICE', 'android.permission.INTERNET', 'allowBackup', 'usesCleartextTraffic']:
        assert marker in manifest, f'Missing {marker}: {filename}'
    for marker in ['allowBackup', 'usesCleartextTraffic']:
        line = next(x for x in manifest.splitlines() if marker in x)
        assert re.search(r'=\(type 0x12\)0x0(?:\s|$)', line), f'Protection not false: {line}'
    signer = cert(apk)
    assert signer
    size = apk.stat().st_size
    assert size < baseline_size, f'No size improvement: {filename}'
    reports.append({'file': filename, 'bytes': size, 'reduction_pct': round(100*(1-size/baseline_size), 2),
                    'abis': architectures, 'sha256': sha(apk),
                    'certificate_sha256': signer, 'same_signer_as_previous': signer == baseline_cert})
report = {'baseline_bytes': baseline_size, 'baseline_sha256': sha(a.baseline),
          'project_assets_identical': len(baseline_assets), 'approved_mascot_assets': len(expected_assets)-len(baseline_assets), 'variant': a.variant,
          'baseline_certificate_sha256': baseline_cert, 'candidates': reports,
          'scope': 'homologation only; physical Android installation and signing continuity not established'}
a.report.write_text(json.dumps(report, indent=2) + '\n')
print(a.report.read_text())
