#!/usr/bin/env python3
"""Stage official Perl128 v0.03 and flat IEC resources. Python 3 standard library."""
import argparse
import hashlib
import io
from pathlib import Path
import urllib.request
import zipfile

BASE = 'https://github.com/oodler577/perl128/releases/download/v0.03/'
# SHA-256 of the *external* upstream SHA256SUMS asset as published by GitHub.
MANIFEST = 'da92ffb0ee5daf0453f9b9c41435f108e66dfdbcb9dd59cc1d8688c05dae7547'
ZIP = 'perl128-0.03.zip'
PROGRAMS = ('PERL128.PRG', 'PERLDOC128.PRG', 'PROVE128.PRG')
IMAGES = ('perl128.d71', 'perl128.d81')


def download(name, expected):
    with urllib.request.urlopen(BASE + name, timeout=60) as handle:
        content = handle.read(2 * 1024 * 1024)
    if hashlib.sha256(content).hexdigest() != expected:
        raise ValueError('Upstream digest mismatch for ' + name)
    return content


def fetch(out):
    checksums = download('SHA256SUMS', MANIFEST)
    hashes = {name: sha for sha, name in (line.split() for line in checksums.decode('ascii').splitlines())}
    data = {ZIP: download(ZIP, hashes[ZIP]), 'perl128-SHA256SUMS': checksums}
    with zipfile.ZipFile(io.BytesIO(data[ZIP])) as z:
        for name in PROGRAMS + IMAGES:
            data[name] = z.read(name)
            if hashlib.sha256(data[name]).hexdigest() != hashes[name]:
                raise ValueError('Bundled file differs from official asset: ' + name)
            if data[name] != download(name, hashes[name]):
                raise ValueError('ZIP member differs from direct release asset: ' + name)
        if any(Path(name).name.upper() in ('PERLDOC.PRG', 'PROVE.PRG') for name in z.namelist()):
            raise ValueError('Legacy utility found in official ZIP')
        for kind, name in enumerate(PROGRAMS):
            raw = data[name]
            if raw[:2] != b'\x01\x1c' or raw[14] != 0x4c or raw[17:23] != b'P128' + bytes((3, kind)):
                raise ValueError('Invalid native startup ABI/kind: ' + name)
        data['perl128-LICENSE.md'] = z.read('LICENSE.md')
        for path in z.namelist():
            if (path in ('demo.pl', 'tests/long.pl', 'tests/bad.pl') or
                    path.startswith('pod/') and path.endswith('.pod') or
                    path.startswith('tests/tap/') and path.endswith('.t') or
                    path.startswith('LICENSES/') and path.endswith('.txt')):
                name = Path(path).name
                if name in data:
                    raise ValueError('Duplicate download name: ' + name)
                data[name] = z.read(path)
    out.mkdir(parents=True, exist_ok=True)
    for name, content in data.items():
        (out / name).write_bytes(content)
    print('Staged %d verified Perl128 files in %s' % (len(data), out))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path, help='fresh staging directory')
    fetch(parser.parse_args().output)
