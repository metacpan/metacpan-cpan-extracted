#!/usr/bin/env python3
"""Run release PRGs in stock x64sc. The monitor emulates UCI commands, not
Ultimate hardware. Drive the real 6502 UI, TCP client and HTTP parser against
the shipped Perl CGI drivers with scratch databases. No Internet writes."""
from pathlib import Path
import os, re, socket, subprocess, struct, signal, sys, time, sqlite3
from contextlib import contextmanager

src = Path(__file__).resolve().parent
root = src.parents[1]
base = Path(sys.argv[1]).resolve()
prgs = base/'build'
rom = os.environ.get('VICE_ROM_PATH', '/usr/share/vice')
out = base/'vice'
out.mkdir(exist_ok=True,parents=True)
symbols = {s[2].lstrip('.'):int(s[1],16) for line in (prgs/'sym').read_text().splitlines()
           if len(s:=line.split())==3}
class Monitor:
    def __init__(self,port):
        self.port=port
    def connect(self):
        self.s=socket.create_connection(('127.0.0.1',self.port),timeout=3)
        self.s.setsockopt(socket.IPPROTO_TCP,socket.TCP_NODELAY,1)
        self.first=True
    def call(self,line):
        self.s.sendall((line+'\n').encode())
        return self.read()
    def read(self):
        data=b''
        while len(re.findall(rb'\([Cc]:\$[\dA-Fa-f]{4}\)',data))<(2 if self.first else 1):
            part=self.s.recv(65536)
            if not part: raise RuntimeError('monitor disconnected')
            data+=part
        self.first=False
        return data.decode(errors='replace')
    def resume(self):
        self.s.sendall(b'g\n')
        self.s.close()
    def mem(self,a,n):
        raw=self.call('m %04x %04x'%(a,a+n-1))
        data=b''.join(bytes.fromhex(s) for s in re.findall(r'>C:[0-9a-fA-F]{4} +((?:[0-9a-fA-F]{2} +){1,16})',raw))
        if len(data)<n: raise ValueError((a,n,len(data),raw[:180]))
        return data[:n]
    def put(self,a,b):
        for i in range(0,len(b),48):
            res=self.call('> %04x '%(a+i)+b[i:i+48].hex(' '))
            if 'ERROR' in res.upper(): raise RuntimeError(res)
    def screen(self):
        data=self.mem(0x400,1000)
        return '\n'.join(''.join(chr(c+64 if c<32 else c) for c in (b&127 for b in data[i:i+40])).rstrip()
                         for i in range(0,1000,40))
    def keys(self,txt):
        # inject PETSCII directly into the KERNAL type-ahead buffer
        data=txt.encode('ascii')
        assert 0<len(data)<=10
        self.put(0x277,data)
        self.put(198,bytes([len(data)]))
    def hook(self):
        # Only replace register I/O in this emulated RAM instance.
        # The distributed files are unchanged. The mailbox lives in the tape buffer.
        self.put(symbols['_u_signature'],bytes.fromhex('a9 01 a2 00 60'))
        self.put(symbols['_u_cancel'],b'\x60')
        self.put(symbols['_u_step'],bytes.fromhex('a9 01 8d 34 03 ad 34 03 d0 fb a2 00 8a 60'))
        self.put(0x334,b'\0')
    def service(self,peer):
        if self.mem(0x334,1)!=b'\1':return False
        n=int.from_bytes(self.mem(symbols['_u_n'],2),'little')
        assert 2<=n<=515,n
        cmd=self.mem(symbols['_u_cmd'],n)
        data,status=peer.dispatch(cmd)
        assert len(data)<=896 and len(status)<256
        self.put(symbols['_u_data'],data)
        self.put(symbols['_u_status'],status)
        self.put(symbols['_u_dlen'],struct.pack('<H',len(data)))
        self.put(symbols['_u_slen'],struct.pack('<H',len(status)))
        self.put(0x334,b'\0')
        return True
@contextmanager
def emulator(name,reu=False):
    with socket.socket() as sock:
        sock.bind(('127.0.0.1',0))
        port=sock.getsockname()[1]
    m=Monitor(port)
    log=out/(name+('-reu' if reu else '')+'.log')
    cmd=['xvfb-run','-a','x64sc','-default','-directory',rom,'-warp','+sound',
         '-remotemonitor','-remotemonitoraddress','ip4://127.0.0.1:%d'%port,
         '-autostartprgmode','1','-autostart',str(prgs/(name+'.PRG'))]
    if name in ("DISK","LOADERDISK"):
        cmd[-2:]=['-drive8type','1541','-drive8truedrive','-8',str(prgs/'PETSGI.d64'),'-autostart',str(prgs/'PETSGI.d64')+(":petsgi" if name=="DISK" else ":petsgi-uci")]
    if os.getenv("REALTIME") and name not in ("DISK","LOADERDISK"):
        cmd.remove('-warp')
        cmd+=['-speed','100']
    if reu:cmd+=['-reu','-reusize','256']
    with log.open('w') as f:
        proc=subprocess.Popen(cmd,stdout=f,stderr=subprocess.STDOUT,start_new_session=True)
        try:
            for _ in range(320):
                if proc.poll() is not None:raise RuntimeError(log.read_text()[-600:])
                text=log.read_text(errors='ignore')
                if 'AUTOSTART: Error' in text:raise RuntimeError('Autostart error '+str(log))
                if 'AUTOSTART: Done.' in text:break
                time.sleep(.1)
            else:raise TimeoutError(str(log))
            time.sleep(.8)
            m.connect()
            yield m
        finally:
            try:
                m.s.sendall(b'quit\n')
                proc.wait(timeout=2)
            except Exception:
                if proc.poll() is None:os.killpg(proc.pid,signal.SIGTERM)

class Peer:
    def __init__(self,model):
        self.model=model
        self.request=b''
        self.response=b''
        self.drop=False
        self.count=0
        self.posts=[]
        self.path=''
    def exchange(self,data):
        header,sep,body=data.partition(b'\r\n\r\n')
        assert sep
        verb,uri,version=header.splitlines()[0].split()
        assert verb in (b'GET',b'POST')
        assert version==b'HTTP/1.0' and b'Host: petsgi.org' in header
        url,_,query=uri.decode('ascii').partition('?')
        assert re.fullmatch('/uci/c64u?/(hello|status|conference|santa|guestbook|diagnostics)',url),url
        _,_,target,app=url.split('/')
        self.path=uri.decode()
        self.count+=1
        if verb==b'POST':
            assert b'Content-Length: %d'%len(body) in header and b'Content-Type: text/plain' in header
            self.posts.append(body)
        print('GET' if verb==b'GET' else 'POST',url,query[:4],flush=True)
        env=dict(os.environ, GATEWAY_INTERFACE='CGI/1.1',
            REQUEST_METHOD=verb.decode(),HTTP_ACCEPT='text/plain',QUERY_STRING=query,
            CONTENT_TYPE='text/plain',CONTENT_LENGTH=str(len(body)),
            PETSGI_SANTA_DB=str(out/'santa.sqlite'),PETSGI_GUESTBOOK_DB=str(out/'guestbook.sqlite'))
        res=subprocess.run(['perl',str(root/'cgi-bin'/target/'ultimate'/(app+'.cgi'))],input=body,
            stdout=subprocess.PIPE,check=True,env=env,cwd=root).stdout
        assert res.startswith(b'Status: '),res[:60]
        return b'HTTP/1.0 '+res[8:]
    def dispatch(self,c):
        t,op=c[:2]
        ok=b'00,OK'
        le=lambda i:struct.pack('<H',i)
        if t==4 and op==40:return self.model,ok
        if t==6:
            if op==1:return b'ULTIMATE HTTP TARGET V1.0',b'000 OK'
            if op==17:
                assert c[2]==1
                self.url=c[3:].split(b'petsgi.org')[1]
                return b'\x02',b'000 OK'
            if op==50:
                r=self.exchange(b'GET '+self.url+b' HTTP/1.0\r\nHost: petsgi.org\r\n\r\n')
                h,_,b=r.partition(b'\r\n\r\n')
                return b,h+b'\r\n\r\n'
            if op==18:return b'',b'000 OK'
        assert t==3,(t,op)
        if op==1:return b'ULTIMATE-II NETWORK INTERFACE V1.0',ok
        if op==2:return b'\2',ok
        if op==5:return (bytes(12) if not c[2] else b'\xc0\xa8\1\x0a'+bytes(8)),ok
        if op==7:
            assert c[2:]==b'P\0petsgi.org\0',c
            self.request=b''
            self.response=None
            return b'\4',ok
        assert c[2]==4
        if op==17:
            cut=min(101,len(c)-3)
            self.request+=c[3:3+cut]
            return le(cut),ok
        if op==16:
            assert c[3:]==b'\0\2'
            if self.response is None:
                self.response=self.exchange(self.request)
                if self.drop and self.request.startswith(b'POST'):
                    self.drop=False
                    self.response=b''
                    return le(0),b'01,CONNECTION CLOSED BY HOST'
                self.first=True
                return b'\xff\xff',b'02,NO DATA: 11'
            n=37 if self.first else 512
            self.first=False
            data,self.response=self.response[:n],self.response[n:]
            if not data:return le(0),b'01,CONNECTION CLOSED BY HOST'
            return le(len(data))+data,ok
        if op==9:return b'',ok
        raise ValueError(c)

def setup():
    for name in ['santa.sqlite','guestbook.sqlite']:
        p=out/name
        if p.exists(): raise SystemExit('Use a new test directory, already exists: '+str(p))
    subprocess.run(['perl','-Ilib','-MPETSGI::App::Santa','-MPETSGI::App::Guestbook','-e',
        'my $s=PETSGI::App::Santa->new(db=>$ARGV[0]);$s->initialize;$s->seed;'
        'PETSGI::App::Guestbook->new(db=>$ARGV[1])->initialize;',str(out/'santa.sqlite'),
        str(out/'guestbook.sqlite')],cwd=root,check=True)

def expect(m,peer,keys,label,snap=None):
    if keys:m.keys(keys)
    end=time.monotonic()+15
    while True:
        m.resume()
        time.sleep(.047)
        m.connect()
        if not m.service(peer):
            screen=m.screen()
            if label in screen and (not os.getenv('REALTIME') or m.mem(198,1)==b'\0'):
                if snap:
                    (out/(snap+'.txt')).write_text(screen+'\n')
                    # Save a real VICE frame from the current emulated display.
                    m.call('screenshot "'+str(out/(snap+'.png'))+'" 2')
                print('PASS',label,flush=True)
                return screen
        if time.monotonic()>end:raise AssertionError((keys,label,m.screen()))

def test():
    setup()
    with emulator("PETSGI",True) as m:
        assert "ENABLE COMMAND INTERFACE" in m.screen()
        print('PASS production without UCI')
        m.hook()
        peer=Peer(b'COMMODORE 64 ULTIMATE')
        def go(keys,label,snap=None):return expect(m,peer,keys,label,snap)
        home="NETWORK APPLICATIONS"
        go('R',home,'ultimate-menu')
        go('1','HELLO FROM PERL!','hello')
        go('B',home)
        go('2',' UTC','status')
        go('B',home)
        go('6','192.168.1.10','diagnostics')
        go('T','4096 BYTES','probes')
        go('H','PROCEED?')
        go('Y','HTTP  ','http')
        go('B',home)
        go('K','OVERWRITE?')
        go('N',home)
        go('K','OVERWRITE?')
        go('Y','CACHE ON','cache')
        go('3','WHAT IS PETSGI?')
        go('N','HOW DOES IT WORK?')
        go('N','WHY PERL?')
        count=peer.count
        go('P','REU ','hit')
        assert peer.count==count
        go('R','TCP ')
        assert peer.count==count+1
        go('B',home)
        go('4','ANNA','santa')
        go('N','PAGE 2 OF')
        go('P','PAGE 1 OF')
        go('W','CHECKED TWICE:')
        go('B','ANNA')
        go('A','FICTIONAL NAME')
        go('IVY\r','IVY')
        go('BOOK\r','BOOK')
        go('SLED\r','SAVE THIS LETTER?','editor')
        go('Y','SAVED SUCCESSFULLY')
        go(' ','AWAITING FIRST CHECK','letter')
        for ordinal,msg in [('FIRST','CHECKED ONCE'),('SECOND','CHECKED TWICE - READY!')]:
            go('C','CONFIRM '+ordinal)
            go('Y','SAVED SUCCESSFULLY')
            go(' ',msg)
        go('E','EDIT THIS LETTER')
        go('\r\x13BALL\r\r','SAVE THIS LETTER?')
        go('Y','SAVED SUCCESSFULLY')
        go(' ','AWAITING FIRST CHECK','edited')
        go('B','ANNA')
        go('B',home)
        go('5','NO ENTRIES YET')
        go('A','NICKNAME')
        go('\x03','NO ENTRIES YET')
        go('A','NICKNAME')
        go('GINGER\r','GINGER')
        go('HELLO\r\r','SIGN PUBLIC')
        peer.drop=True
        go('Y','CHECK RECEIPT ONLY','lost-reply')
        count=len(peer.posts)
        go('\r','SAVED SUCCESSFULLY')
        assert len(peer.posts)==count
        go(' ','C64 ULTIMATE / UCI','postcard')
        go('B','GINGER')
        go('B',home)
        go('C','C64 + ULTIMATE II+')
        go('5','GINGER')
        go('A','NICKNAME')
        go('STAR\r','STAR')
        go('HI\r\r','SIGN PUBLIC')
        go('Y','SAVED SUCCESSFULLY')
        go(' ','C64 / ULTIMATE II+','cartridge-postcard')
        go('B','STAR')
        go('B',home)
        go('4','ABIGAIL')
        go('A','FICTIONAL NAME')
        go('RITA\r','RITA')
        go('KITE\r\r','SAVE THIS LETTER?')
        go('Y','SAVED SUCCESSFULLY')
        go(' ','AWAITING FIRST CHECK')
        go('E','EDIT THIS LETTER')
        with sqlite3.connect(out/'santa.sqlite') as db:
            db.execute("update child set rev=rev+1 where name='RITA'")
        go('\r\r\r','SAVE THIS LETTER?')
        go('Y','409 CONFLICT','conflict')
        go(' ','ABIGAIL')
        go('B',home)
        go('Q','READY.')
    with sqlite3.connect(out/'guestbook.sqlite') as db:
        assert db.execute("select alias,platform,interface from entry order by id").fetchall()==[('GINGER','c64u','ultimate'),('STAR','c64','ultimate')]
    with sqlite3.connect(out/'santa.sqlite') as db:
        assert db.execute("select toy1,toy2,checks,rev from child where name='IVY'").fetchall()==[('BALL','SLED',0,4)]
    for name,label in [('HELLO','HELLO FROM PERL!'),('STATUS',' UTC'),('CONFERENCE','WHAT IS PETSGI?'),
                       ('SANTA','ANNA'),('GUESTBOOK','GINGER'),('UCIDIAG','192.168.1.10')]:
        with emulator(name) as m:
            assert 'ENABLE COMMAND INTERFACE' in m.screen()
            m.hook()
            peer=Peer(b'ULTIMATE-II+')
            assert 'C64 + ULTIMATE II+' in expect(m,peer,'R',label)
    with emulator('PETSGI') as m:
        m.hook()
        peer=Peer(b'UNKNOWN')
        expect(m,peer,'R','WHICH MACHINE')
        expect(m,peer,'C','NETWORK APPLICATIONS')
        expect(m,peer,'K','OVERWRITE?')
        expect(m,peer,'Y','REU UNAVAILABLE')
        expect(m,peer,' ','CACHE OFF')
        expect(m,peer,'3','WHAT IS PETSGI?')
        expect(m,peer,'N','HOW DOES IT WORK?')
        expect(m,peer,'P','WHAT IS PETSGI?')
    with emulator("DISK") as m:
        assert "ENABLE COMMAND INTERFACE" in m.screen(),m.screen()
        m.hook()
        expect(m,Peer(b'ULTIMATE-II+'),'R','NETWORK APPLICATIONS')
        print('PASS D64 autoboot')
    print('PASS launchers, private forms, UCI socket simulation, VICE 256 KiB REU')

if __name__=='__main__':test()
