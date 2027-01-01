#!/usr/bin/env python3
# Opt-in, GET-only test of the compiled PRG's network path via a host
# socket substituted for UCI's $03 TCP engine. No production mutations.
from pathlib import Path
import runpy, socket, re
env=runpy.run_path(str(Path(__file__).with_name('test-net.py')))
expected=[]
HOK=env["HOK"]
class Web(env["Peer"]):
    def dispatch(self,c):
        if c[:2]==b'\x03\x10' and not self.done:
            assert self.wire.startswith(b'GET '+self.path+b' HTTP/1.0\r\nHost: petsgi.org\r\n')
            assert self.wire.count(b'\r\n\r\n')==1 and self.wire.endswith(b'\r\n\r\n')
            self.response=self.fetch(bytes(self.wire))
            self.done=True
        if c[:2]==b'\x06\x11':
            assert c[2:]==b'\x01http://petsgi.org'+self.path and self.path.endswith(b'/hello')
            return b'\x02',HOK
        if c[:2]==b'\x06\x32':
            assert c[2:]==b'\x02\xff' and self.path.endswith(b'/hello')
            raw=self.fetch(b'GET '+self.path+b' HTTP/1.1\r\nHost: petsgi.org\r\n\r\n')
            h,_,b=raw.partition(b'\r\n\r\n')
            assert len(h)+4<=255
            self.get_http=(b,h+b'\r\n\r\n')
        return super().dispatch(c)
    def fetch(self,request):
        assert re.fullmatch(rb'/uci/c64u?/(?:hello|status|guestbook|santa|conference|diagnostics(?:\?p=(?:257|4096))?)',self.path)
        assert request.startswith(b'GET ') and b'POST ' not in request
        with socket.create_connection(('petsgi.org',80),timeout=6) as sock:
            sock.sendall(request)
            raw=b''
            while len(raw)<6200:
                chunk=sock.recv(1024)
                if not chunk: break
                raw+=chunk
                h,sep,b=raw.partition(b'\r\n\r\n')
                if sep:
                    n=int(re.search(rb'content-length: *(\d+)',h.lower())[1])
                    if len(b)>=n: break
        assert sep and h.startswith((b'HTTP/1.1 200 ',b'HTTP/1.0 200 ')) and len(b)==n
        if b'?p=' in self.path:
            assert b==bytes(i&255 for i in range(int(self.path.split(b'=')[1])))
        else:
            assert len(b)<=768 and b.endswith(b'\n') and b'|' in b
        self.wanted=b
        self.headers=len(h)+4
        return raw

for machine in ('c64','c64u'):
    for case in ('hello','status','guestbook','santa','conference','diagnostics','diagnostics?p=257','diagnostics?p=4096','hello.http'):
        p=Web()
        p.init()
        http=case.endswith('.http')
        p.path=f'/uci/{machine}/{case.removesuffix(".http")}'.encode()
        p.done=False
        p.fragment=359
        p.max_write=93
        p.write('path',p.path+b'\x00')
        p.write('mode',bytes([2 if http else 0]))
        code=p.call('main')
        assert code==200 and not p.connected, (machine,case,code,p.string('net_error'))
        base=env['LABEL']['net_body']; n=env['LABEL']['net_len']
        assert p.ram[n:n+2]==env['word'](len(p.wanted))
        assert p.ram[base:base+len(p.wanted)+1]==p.wanted+b'\x00'
        expected.append((machine,case))
        print('PASS',machine,case,'header',p.headers,'body',len(p.wanted),flush=True)
print('TOTAL',len(expected))
