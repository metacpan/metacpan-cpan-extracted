#!/usr/bin/env python3
"""Stock VICE, running the released bootstrap and the actual CGI-created
programs. Only the three low-level UCI functions are hooked in emulated
RAM after testing absent hardware. The default peer has no network access."""
from pathlib import Path
import os, re, socket, subprocess, time
import vice as v

v.symbols={s[2].lstrip('.'):int(s[1],16) for line in (v.prgs/'loader.sym').read_text().splitlines()
           if len(s:=line.split())==3}
class Server(v.Peer):
    fault=''
    def exchange(self,data):
        header,sep,body=data.partition(b'\r\n\r\n')
        assert sep and not body and b'Accept: application/octet-stream' in header
        assert b'Host: petsgi.org\r\n' in header
        verb,uri,version=header.splitlines()[0].split()
        assert verb==b'GET' and version==b'HTTP/1.0'
        match=re.fullmatch(rb'/uci/(c64u?)/prg\?p=([0-7])',uri)
        assert match,uri
        machine,pg=(s.decode() for s in match.groups())
        self.path=uri.decode()
        print('GET',self.path,flush=True)
        self.count+=1
        if os.environ.get('UCI_LIVE')=='1':
            with socket.create_connection(('petsgi.org',80),timeout=8) as sock:
                sock.sendall(data)
                r=b''
                while len(r)<6200:
                    d=sock.recv(1024)
                    if not d:break
                    r+=d
        else:
            env=dict(os.environ,REQUEST_METHOD='GET',QUERY_STRING='p='+pg,
                HTTP_ACCEPT='application/octet-stream',GATEWAY_INTERFACE='CGI/1.1',
                PETSGI_SANTA_DB=str(v.out/'santa.sqlite'),
                PETSGI_GUESTBOOK_DB=str(v.out/'guestbook.sqlite'))
            r=subprocess.run(['perl',str(v.root/'cgi-bin'/machine/'ultimate/prg.cgi')],
                input=b'',stdout=subprocess.PIPE,env=env,cwd=v.root,check=True).stdout
            assert r.startswith(b'Status: 200 '),r[:180]
            r=b'HTTP/1.0 '+r[8:]
        headers,sep,prg=r.partition(b'\r\n\r\n')
        assert sep and prg[:2]==b'\1\10',r[:300]
        assert b'content-type: application/octet-stream' in headers.lower()
        assert int(re.search(rb'content-length: *(\d+)',headers.lower())[1])==len(prg)
        self.prg=prg
        fault,self.fault=self.fault,''
        if fault=='link':return headers+sep+prg[:2]+b'\0\0'+prg[4:]
        if fault=='sys':return headers+sep+prg.replace(b'\x9e16408',b'\x9e49152')
        if fault=='type':return r.replace(b'application/octet-stream',b'text/html')
        if fault=='truncated':return r[:-1]
        if fault=='address':return headers+sep+b'\x01\x1c'+prg[2:]
        return r

def readword(m,a):return int.from_bytes(m.mem(a,2),'little')
def test(machine,disk=False):
    peer=Server(b'COMMODORE 64 ULTIMATE' if machine=='c64u' else b'ULTIMATE-II+')
    with v.emulator('LOADERDISK' if disk else 'PETSGI-UCI') as m:
        print(m.screen(),flush=True)
        assert 'ENABLE COMMAND INTERFACE' in m.screen(),m.screen()
        top=readword(m,0x37)
        m.hook()
        def go(k,text,snap=None):
            return v.expect(m,peer,k,text,snap)
        def page(k,num,title,snap=None):
            n=peer.count
            s=go(k,'Q QUIT',snap)
            assert 'POWERED BY PERL PETSGI' in s and title in s and ('C64 ULTIMATE' if machine=='c64u' else 'C64 / ULTIMATE II+') in s,s
            assert peer.path==f'/uci/{machine}/prg?p={num}' and peer.count==n+1
            assert m.mem(0x801,len(peer.prg)-2)==peer.prg[2:]
            assert readword(m,0x2b)==0x801 and readword(m,0x2d)==0x7ff+len(peer.prg)
            assert readword(m,0x37)==0x4000
            assert 'ERROR' not in s
            print('PASS',title,len(peer.prg),'exact bytes in RAM',flush=True)
            return s
        go('R','LOAD AND RUN FROM PETSGI.ORG','start')
        home='PETSGI PROGRAMS'
        page('U' if machine=='c64u' else 'C',0,home,machine+'-programs')
        page('1',1,'HELLO FROM PERL!',machine+'-hello')
        page('B',0,home)
        if not disk:
            t=page('2',2,' UTC')
            time.sleep(1.1)
            assert page('R',2,' UTC','clock')!=t
            page('B',0,home)
            page('3',3,'WHAT IS PETSGI?')
            page('N',4,'HOW DOES IT WORK?')
            page('N',5,'WHY PERL?')
            page('P',4,'HOW DOES IT WORK?')
            page('B',0,home)
            assert 'UNAVAILABLE' not in page('4',6,"SANTA'S GOOD LIST")
            page('B',0,home)
            assert 'UNAVAILABLE' not in page('5',7,'CHRISTMAS GUESTBOOK')
            page('B',0,home)
            go('U','RETURN OPEN')
            go('PETSGI.OR','> PETSGI.OR')
            go('G/UCI/C64','> PETSGI.ORG/UCI/C64')
            go(('U' if machine=='c64u' else '')+'/PRG?P=1','> PETSGI.ORG/UCI/'+machine.upper()+'/PRG?P=1')
            page('\r',1,'HELLO FROM PERL!')
            page('B',0,home)
            for what,err in [('sys','REJECTED BASIC PROGRAM'),('link','REJECTED BASIC PROGRAM'),
                             ('address','REJECTED BASIC PROGRAM'),('type','EXPECTED A BASIC PROGRAM'),
                             ('truncated','TRUNCATED HTTP REPLY')]:
                old=peer.prg
                peer.fault=what
                go('1',err)
                assert m.mem(0x801,len(old)-2)==old[2:]
                page('B',0,home)
        go('Q','READY.')
        assert readword(m,0x37)==top and readword(m,0x2d)==0x803
        go('PRINT2+2\r',' 4')
        print('PASS BASIC workspace restored',flush=True)
if __name__=='__main__':
    if os.environ.get('UCI_LIVE')!='1':v.setup()
    test('c64u')
    test('c64')
    test('c64u',True)
    print('PASS PRG handoff and navigation on both profiles plus disk')
