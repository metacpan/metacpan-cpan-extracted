#!/usr/bin/env python3
"""Verify the public endpoint against the local immutable build."""
import argparse, hashlib, json, urllib.request, urllib.error
from pathlib import Path
p=argparse.ArgumentParser()
p.add_argument('assets',type=Path)
p.add_argument('--url',default='http://petsgi.org/perl128.cgi')
a=p.parse_args()
def request(path='',method='GET',headers=None):
    h={'User-Agent':'MEATLOAF/20261219.21 (C128; 8502; 7; NTSC; EN;)', **(headers or {})}
    r=urllib.request.Request(a.url+path,headers=h,method=method)
    try: return urllib.request.urlopen(r,timeout=15)
    except urllib.error.HTTPError as e: return e
manifest=json.loads((a.assets/'manifest.json').read_text())
for item in manifest.values():
    name=item['name']
    path='/'+name
    with request(path) as r:
        assert r.status==200,(name,r.status)
        data=r.read()
        assert hashlib.sha256(data).hexdigest()==item['sha256'],name
        assert int(r.headers['Content-Length'])==len(data)==item['size'],name
    with request(path.upper(),method='HEAD') as r:
        assert r.status==200 and int(r.headers['Content-Length'])==len(data) and not r.read(),name
    if len(data)>256:
        for start in (0,256,len(data)-1):
            end=min(start+255,len(data)-1)
            with request(path.upper(),headers={'Range':f'bytes={start}-{end}'}) as r:
                assert r.status==206 and r.headers['Content-Range']==f'bytes {start}-{end}/{len(data)}',name
                assert r.read()==data[start:end+1],name
    print('PASS',name,flush=True)
with request(headers={'Accept':'text/html'}) as r:
    assert r.status==200 and r.headers['Content-Type'].startswith('text/html')
    html=r.read()
    assert b'Perl128 0.03' in html and b'p8vi 0.7.0' in html
with request() as r: assert r.read()==(a.assets/'MENU.PRG').read_bytes()
with request('/NOT-ALLOWED') as r: assert r.status==404
with request('/manifest.json') as r: assert r.status==404
for legacy in ('PERLDOC.PRG','PROVE.PRG','perl128-0.02.zip'):
    with request('/'+legacy) as r: assert r.status==404, legacy
assert not {'PERLDOC.PRG','PROVE.PRG'} & manifest.keys()
for kind,name in enumerate(('PERL128.PRG','PERLDOC128.PRG','PROVE128.PRG')):
    raw=(a.assets/name).read_bytes()
    assert raw[17:23]==b'P128'+bytes((3,kind)),name
with request('/PERL128.PRG',method='POST') as r: assert r.status==405
with request('/PERL128.PRG',headers={'Range':'bytes=999999999-'}) as r: assert r.status==416 and r.headers['Content-Range']==f'bytes */{manifest["PERL128.PRG"]["size"]}'
with request('/PERL128.PRG',headers={'Range':'bytes=-17'}) as r: assert r.status==206 and r.read()==(a.assets/'PERL128.PRG').read_bytes()[-17:]
print(f'PASS: {len(manifest)} public downloads, HEAD, partial ranges, HTML, menu and rejection checks')
