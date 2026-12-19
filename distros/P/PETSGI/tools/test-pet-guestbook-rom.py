#!/usr/bin/env python3
"""Optional maintainer proof: firmware-backed VICE -> CGI -> disposable shared SQLite."""
import argparse
import os
import pathlib
import sqlite3
import subprocess
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--vice-root',type=pathlib.Path,required=True)
parser.add_argument('--evidence',type=pathlib.Path,required=True)
args=parser.parse_args()
vice=args.vice_root.resolve()
evidence=args.evidence.resolve()
evidence.mkdir(parents=True,exist_ok=True)
root=pathlib.Path(__file__).resolve().parents[1]
cgi=root/'cgi-bin/pet40/petdisk-max/guestbook.cgi'
with tempfile.TemporaryDirectory(prefix='petsgi-pet-guestbook-') as tmp:
    work=pathlib.Path(tmp)
    db=work/'guestbook.sqlite'
    subprocess.run(['perl','-I'+str(root/'lib'),'-MPETSGI::App::Guestbook','-e',
                    'my $g=PETSGI::App::Guestbook->new(db=>$ARGV[0]);$g->initialize;',str(db)],check=True)
    seen=[]
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self): self.cgi()
        def do_PUT(self): self.cgi()
        def cgi(self):
            u=urlsplit(self.path)
            size=int(self.headers.get('Content-Length',0))
            env=dict(os.environ,REQUEST_METHOD=self.command,QUERY_STRING=u.query,
                     CONTENT_LENGTH=str(size),CONTENT_TYPE=self.headers.get('Content-Type',''),
                     REMOTE_ADDR='127.0.0.1',HTTP_HOST='127.0.0.1',
                     HTTP_USER_AGENT=self.headers.get('User-Agent',''),SERVER_PROTOCOL='HTTP/1.0',
                     SCRIPT_NAME='/guestbook.cgi',GATEWAY_INTERFACE='CGI/1.1',
                     PETSGI_GUESTBOOK_DB=str(db),PETSGI_CACHE=str(work/'cache'))
            body=self.rfile.read(size) if size else b''
            p=subprocess.run([str(cgi)],input=body,env=env,capture_output=True)
            head,sep,data=p.stdout.partition(b'\r\n\r\n')
            if not sep:
                print('CGI error',p.stderr,flush=True);self.send_error(500);return
            status=200
            for line in head.splitlines():
                if line.lower().startswith(b'status:'):status=int(line.split()[1])
            seen.append((self.command,u.query,status))
            print(self.command,u.query,status,flush=True)
            if p.stderr:print(p.stderr.decode(),flush=True)
            self.send_response(status)
            self.send_header('Content-Length',str(len(data)))
            self.end_headers();self.wfile.write(data)
        def log_message(self,*a): pass
    with ThreadingHTTPServer(('127.0.0.1',0),Handler) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        endpoint=f'http://127.0.0.1:{server.server_port}/guestbook.cgi'
        keys='load"guestbook",8\\nrun\\napet visitor\\nmerry christmas\\nhello from pet\\ny'
        cmd=[str(vice/'src/xpet'),'-default','-model','4032','-directory',str(vice/'data'),
             '+sound','-petdiskmaxfw8',endpoint,'-petdiskmaxwrite8','-keybuf',keys]
        with open(evidence/'vice.log','wb') as log:
            p=subprocess.Popen(cmd,cwd=work,stdout=log,stderr=subprocess.STDOUT)
            try:
                for _ in range(40):
                    time.sleep(1)
                    if any(m=='GET' and 'file=R_' in q and 's=0' in q and code==200 for m,q,code in seen):
                        time.sleep(2);break
                subprocess.run(['import','-window','root',str(evidence/'receipt.png')],check=True)
            finally:
                p.terminate()
                try:p.wait(timeout=5)
                except subprocess.TimeoutExpired:p.kill();p.wait()
        with sqlite3.connect(db) as conn:
            rows=conn.execute('SELECT alias,message1,message2 FROM entry').fetchall()
        print('RESULT',rows,flush=True)
        assert rows==[('PET VISITOR','MERRY CHRISTMAS','HELLO FROM PET')],rows
        assert len([x for x in seen if x[0]=='PUT' and x[2]==200])==1,seen
        assert any(m=='GET' and 'file=R_' in q and code==200 for m,q,code in seen),seen
        print('PASS: native PET client -> firmware PUT -> shared SQLite -> receipt',flush=True)
