#!/usr/bin/env python3
"""Extract the C128 subset from p8ug's published p8vi archive, byte for byte."""
import argparse
import hashlib
import io
from pathlib import Path
import urllib.request
import zipfile

TAG = 'v0.7.0'
ARCHIVE = 'p8vi-' + TAG
URL = f'https://github.com/p8ug/p8vi/releases/download/{TAG}/{ARCHIVE}.zip'
# SHA-256 reported for the release asset by GitHub's releases API.
SHA256 = '9d825d59698c11961a21bd199ffac4d38e76288679df223b013c00e05a64f07e'
MEMBERS = ('p8vi-c128.prg', 'p8vi-c128x.prg', 'oscii.fnt', 'QUICKSTART.md', 'LICENSE')


def fetch(dest, archive=None):
    if archive is not None:
        data = Path(archive).read_bytes()
    else:
        with urllib.request.urlopen(URL, timeout=60) as response:
            data = response.read()
    if hashlib.sha256(data).hexdigest() != SHA256:
        raise SystemExit(f'Checksum mismatch for {ARCHIVE}.zip')
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        files = {key: z.read(f'{ARCHIVE}/{key}') for key in MEMBERS}
    dest = Path(dest)
    dest.mkdir(parents=True, exist_ok=True)
    for key, payload in files.items():
        (dest / key).write_bytes(payload)
        print(f'{hashlib.sha256(payload).hexdigest()}  {key}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('dest', type=Path, help='Output directory for the five release files')
    parser.add_argument('--archive', type=Path, help='Use a local copy of the upstream ZIP')
    opts = parser.parse_args()
    fetch(opts.dest, opts.archive)
