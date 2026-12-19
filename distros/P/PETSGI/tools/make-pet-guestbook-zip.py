#!/usr/bin/env python3
"""Build the standalone Windows PET Guestbook from the pinned VICE beta 2 ZIP."""
import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
RUNTIME_SHA = '426226cae4b3656560487dc9c6a0b09e08372144ad6ba9da3d901837b74d6ed0'
SOURCE = 'https://github.com/oodler577/vice-petdisk-max/tree/dd524e9dd497c7c5c253ef8bf052988a0650ab0e'
RELEASE = 'https://github.com/oodler577/vice-petdisk-max/releases/tag/petdisk-max-0.1.0-beta.2'

def sha(data):
    return hashlib.sha256(data).hexdigest()

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('runtime', type=Path, help='official VICE-PETdisk-MAX-win64.zip (beta 2)')
    parser.add_argument('output', type=Path, help='destination PETSGI-PET-GUESTBOOK.zip')
    parser.add_argument('--web-root', type=Path, default=ROOT/'web/public',
                        help='generated public tree with the desired server configuration')
    args = parser.parse_args()
    if sha(args.runtime.read_bytes()) != RUNTIME_SHA:
        parser.error('runtime ZIP SHA-256 does not match the pinned beta 2 release')
    if args.runtime.resolve() == args.output.resolve():
        parser.error('runtime and output must be different files')
    app = args.web_root / 'pet40/petdisk-max'
    client = ROOT / 'client/pet40/petdisk-max'
    readme = (client/'README.md').read_text(encoding='utf-8')
    readme += ('\n\nBundled VICE runtime: PETdisk MAX 0.1.0-beta.2 (Windows x64).\n'
               f'Corresponding source: {SOURCE}\nRelease: {RELEASE}\n'
               f'Original ZIP SHA-256: {RUNTIME_SHA}\n'
               'The upstream runtime and its COPYING, source information and dependency licenses '
               'are retained unchanged. See SHA256SUMS.txt for the original runtime and '
               'SHA256SUMS-GUESTBOOK.txt for the PETSGI additions.\n')
    additions = {
        'README-GUESTBOOK.txt': readme.encode('utf-8'),
        'PETSGI-GUESTBOOK.bat': (app/'PETSGI-GUESTBOOK.bat').read_bytes(),
        'PETDISK-GUESTBOOK.CFG': (app/'PETDISK-GUESTBOOK.CFG').read_bytes(),
        'GUESTBOOK-START.PRG': subprocess.check_output(
            ['perl', str(client/'guestbook-bootstrap.pl')], cwd=ROOT),
    }
    additions['SHA256SUMS-GUESTBOOK.txt'] = ''.join(
        f'{sha(data)} *{name}\n' for name, data in sorted(additions.items())
    ).encode('ascii')
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=args.output.parent) as temp:
        work = Path(temp)/'guestbook.zip'
        shutil.copyfile(args.runtime, work)
        with zipfile.ZipFile(work, 'a', compression=zipfile.ZIP_DEFLATED, compresslevel=9) as z:
            old_names = {name.casefold() for name in z.namelist()}
            if any(name.casefold() in old_names for name in additions):
                raise ValueError('Guestbook additions would overwrite upstream files')
            for name, data in additions.items():
                z.writestr(name, data)
        with zipfile.ZipFile(work) as result, zipfile.ZipFile(args.runtime) as original:
            if result.testzip() is not None:
                raise ValueError('failed ZIP CRC verification')
            for entry in original.infolist():
                if original.read(entry) != result.read(entry.filename):
                    raise ValueError(f'upstream file changed: {entry.filename}')
            for name, data in additions.items():
                if result.read(name) != data:
                    raise ValueError(f'addition changed: {name}')
        work.replace(args.output)
    print(f'{args.output}: {args.output.stat().st_size} bytes; SHA-256 {sha(args.output.read_bytes())}')

if __name__ == '__main__':
    main()
