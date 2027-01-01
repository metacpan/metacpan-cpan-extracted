#!/usr/bin/env python3
"""Check registered Meatloaf shortcodes, publishing only verified mappings."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import tempfile
import urllib.request
import urllib.error
from urllib.parse import urlsplit

MAPPINGS = {
    'PERL128MENU':'MENU.PRG',
    'PERL128':'PERL128.PRG',
    'PERLDOC128':'PERLDOC128.PRG',
    'PROVE128':'PROVE128.PRG',
    'P8VI128':'p8vi-c128.prg',
    'P8VI128X':'p8vi-c128x.prg',
    'PERL128D71':'kit.d71',
    'PERL128D81':'kit.d81',
}
BASE = 'http://petsgi.org/perl128.cgi'
API = 'https://api.meatloaf.cc/?'
UA = 'MEATLOAF/20261219.21 (C128; 8502; 7; NTSC; EN;)'

def fetch(url, headers=None):
    request=urllib.request.Request(url, headers={'User-Agent':UA, **(headers or {})})
    return urllib.request.urlopen(request, timeout=12)

def verify(root):
    manifest=json.loads((root/'manifest.json').read_text())
    verified=[]
    for code, name in MAPPINGS.items():
        href=BASE if name=='MENU.PRG' else BASE+'/'+name
        item=manifest[name.upper()]
        try:
            with fetch(API+code) as r:
                # Check the actual redirect destination and content.
                final=urlsplit(r.geturl())
                expected=urlsplit(href)
                if final.scheme not in ('http','https') or final.netloc.lower()!=expected.netloc or final.path.lower()!=expected.path.lower() or final.query:
                    raise ValueError('unexpected redirect: '+r.geturl())
                if r.status!=200 or hashlib.sha256(r.read(item['size']+1)).hexdigest()!=item['sha256']:
                    raise ValueError('download differs from pinned asset')
            with fetch(API+code, {'Range':'bytes=0-255'}) as r:
                end=min(255,item['size']-1)
                if r.status!=206 or r.headers.get('Content-Range')!=f'bytes 0-{end}/{item["size"]}' or r.read()!=(root/name).read_bytes()[:256]:
                    raise ValueError('range redirect differs')
        except (OSError,ValueError) as e:
            print(f'PENDING {code}: {e}',flush=True)
            continue
        print(f'PASS {code} -> {href}',flush=True)
        verified.append((code,name,href))
    return verified

def publish(root, verified):
    path=root/'index.html'
    html=path.read_text()
    block=''
    if verified:
        block='<h2>Verified Meatloaf shortcodes</h2><p>The following aliases return the exact published bytes and support ranged reads. Use the native C128 mode and the appropriate device number.</p><ul>'
        for code,name,href in verified:
            command=f'LOAD"ML:{code}",8'+('' if name=='MENU.PRG' else ',1')
            extra=' Mount this disk image via Meatloaf before using LOAD"PERL128.PRG",8,1.' if name.endswith(('.d71','.d81')) else f' <code>{command}</code> then <code>RUN</code>.'
            block+=f'<li><code>ML:{code}</code> — <a href="{urlsplit(href).path}">{name}</a>.{extra}</li>'
        block+='</ul>'
    start='<!-- VERIFIED_SHORTCODES -->'
    stop='<!-- END_VERIFIED_SHORTCODES -->'
    if start not in html: raise ValueError('shortcode marker missing')
    html=re.sub(re.escape(start)+'.*?'+re.escape(stop),start,html,flags=re.S)
    html=html.replace(start,start+block+stop,1)
    with tempfile.NamedTemporaryFile(mode='w',encoding='utf-8',dir=root,delete=False) as f:
        f.write(html)
        tmp=Path(f.name)
    os.chmod(tmp,stat.S_IMODE(path.stat().st_mode))
    os.replace(tmp,path)

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--root',type=Path,default=Path('/var/www/petsgi/perl128/current'))
    p.add_argument('--publish',action='store_true')
    a=p.parse_args()
    verified=verify(a.root)
    if a.publish: publish(a.root,verified)
    print(f'{len(verified)} of {len(MAPPINGS)} aliases verified')
