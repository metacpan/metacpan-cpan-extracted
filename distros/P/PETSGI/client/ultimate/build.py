#!/usr/bin/env python3
"""Build and verify eight Ultimate PRGs, disk, and downloadable source kit."""
import argparse, hashlib, shutil, subprocess, zipfile
from pathlib import Path
src=Path(__file__).resolve().parent
root=src.parents[1]
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('output',type=Path,help='dedicated scratch directory outside the tree')
args=parser.parse_args()
out=args.output.resolve()
if out==src or src in out.parents or (root/'lib/PETSGI.pm').exists() and (root==out or root in out.parents):
    parser.error('keep the build directory outside the source tree')
build=out/'build'
build.mkdir(parents=True,exist_ok=True)
names='PETSGI HELLO STATUS CONFERENCE SANTA GUESTBOOK UCIDIAG'.split()
for fn in ('main.c','cache.c','cache.h','ascii.h','net.c','net.h','xfer.s','xfer.h',
           'gate.s','loader.c','loader.cfg','profile.c','profile.h'):
    shutil.copyfile(src/fn,build/fn)
def run(*cmd):
    subprocess.run(cmd,cwd=build,check=True,stdout=subprocess.DEVNULL)
run('cl65','-t','c64','-Oirs','-Ln','sym','-m','map','-o','PETSGI.PRG','main.c','net.c','xfer.s','cache.c')
prg=(build/'PETSGI.PRG').read_bytes()
tag=b'UCI-008/0'
if prg.count(tag)!=1 or prg[:2]!=b'\x01\x08' or b'\x9e2061' not in prg[:15]:
    raise ValueError('missing startup selector or BASIC SYS stub')
disk='PETSGI.d64'
(build/disk).unlink(missing_ok=True)
cmd=['c1541','-format','petsgi uci 0.008,08','d64',disk]
files=[]
for i,name in enumerate(names):
    data=prg.replace(tag,b'UCI-008/%d'%i)
    path=build/(name+'.PRG')
    path.write_bytes(data)
    files.append(path)
    cmd+=['-write',path.name,name.lower()]
run('cl65','-t','c64','-C','loader.cfg','-D','PETSGI_LOADER','-Oirs','-Ln','loader.sym',
    '-m','loader.map','-o','PETSGI-UCI.PRG','gate.s','loader.c','profile.c','net.c','xfer.s')
loader=build/'PETSGI-UCI.PRG'
image=loader.read_bytes()
if image[:14]!=bytes.fromhex('01 08 0b 08 0a 00 9e 32 30 36 31 00 00 00'):
    raise ValueError('bad loader entry point')
if not all(image[257+3*i]==0x4c for i in range(10)):
    raise ValueError('missing resident SYS table')
names.append('PETSGI-UCI')
files.append(loader)
cmd+=['-write',loader.name,'petsgi-uci']
run(*cmd)
files.append(build/disk)
# Check directory bytes too. The PETSCII name in LOAD must match exactly.
img=(build/disk).read_bytes()
directory=(17*21+1)*256
if len(img)!=174848: raise ValueError('bad disk size')
for i,name in enumerate(names):
    o=directory+2+32*i
    if img[o]!=0x82 or img[o+3:o+19].rstrip(b'\xa0')!=name.encode():
        raise ValueError('wrong D64 type or PETSCII name for '+name)
    p=build/'verify.prg'
    p.unlink(missing_ok=True)
    run('c1541',disk,'-read',name.lower(),p.name)
    if p.read_bytes()!=files[i].read_bytes():raise ValueError('bad disk copy '+name)
    p.unlink()
sums=build/'SHA256SUMS'
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()+'  '+p.name+'\n'
sums.write_text(''.join(map(sha,files)))
archive=build/'PETSGI-0.008-Ultimate.zip'
with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED) as z:
    def add(p,name):
        info=zipfile.ZipInfo(name,date_time=(2026,12,29,0,0,0))
        info.external_attr=0o100644<<16
        z.writestr(info,p.read_bytes(),compress_type=zipfile.ZIP_DEFLATED)
    for p in files+[sums]:add(p,p.name)
    add(src/'README.md','README.md')
    for p in sorted(src.iterdir()):
        if p.is_file() and p.suffix in ('.c','.s','.h','.py','.md','.conf','.cfg'):
            add(p,'client/ultimate/'+p.name)
    for p in sorted((src/'tests').glob('*')):
        if p.suffix in ('.c','.s','.py','.h'):add(p,'client/ultimate/tests/'+p.name)
with zipfile.ZipFile(archive) as z:
    if z.testzip():raise ValueError('ZIP CRC failed')
(build/'SHA256SUMS.txt').write_text(sums.read_text()+sha(archive))
print((build/'SHA256SUMS.txt').read_text(),end='')
print('Verified eight PRGs with BASIC startup, D64 directory and readback.')
