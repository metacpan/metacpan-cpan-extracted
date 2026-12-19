from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit
import os, subprocess, tempfile, threading, time, signal, sqlite3
from pathlib import Path
root=Path(__file__).resolve().parents[1]
vice=Path(os.environ.get('VICE_PETDISK_ROOT','/root/projects/vice-petdisk-max/vice'))
dir=Path(tempfile.mkdtemp(prefix="pet-santa-rom-"))
db=dir/'santa.sqlite'
subprocess.run(['perl','-I'+str(root/'lib'),'-MPETSGI::App::Santa','-e','my $s=PETSGI::App::Santa->new(db=>$ARGV[0]);$s->initialize;$s->seed;',str(db)],check=True)
seen=[]
class Handler(BaseHTTPRequestHandler):
 def do_GET(self): self.cgi()
 def do_PUT(self): self.cgi()
 def cgi(self):
  url=urlsplit(self.path); n=int(self.headers.get("Content-Length",0))
  env=dict(os.environ,REQUEST_METHOD=self.command,QUERY_STRING=url.query,CONTENT_LENGTH=str(n),CONTENT_TYPE=self.headers.get("Content-Type",""),REMOTE_ADDR="127.0.0.1",HTTP_USER_AGENT=self.headers.get("User-Agent",""),HTTP_HOST="127.0.0.1",SERVER_PROTOCOL="HTTP/1.0",SCRIPT_NAME="/santa-write.cgi",GATEWAY_INTERFACE="CGI/1.1",PETSGI_SANTA_DB=str(db),PETSGI_CACHE=str(dir/"cache"))
  body=self.rfile.read(n) if n else b""
  p=subprocess.run([str(root/'cgi-bin/pet40/petdisk-max/santa-write.cgi')],input=body,env=env,capture_output=True)
  head,sep,data=p.stdout.partition(b"\r\n\r\n")
  if not sep: head,sep,data=p.stdout.partition(b"\n\n")
  if not sep:
   print("CGI failure",p.returncode,p.stderr,p.stdout,flush=True);self.send_error(500);return
  status=200
  for line in head.splitlines():
   if line.lower().startswith(b"status:"): status=int(line.split()[1])
  seen.append((self.command,url.query,status))
  print(self.command,url.query,status,flush=True)
  if self.command=="PUT": print("PUT bytes",len(body), "CGI stderr",p.stderr,flush=True)
  self.send_response(status);self.send_header("Content-Length",str(len(data)));self.end_headers();self.wfile.write(data)
 def log_message(self,*a): pass
with ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
 threading.Thread(target=server.serve_forever,daemon=True).start()
 endpoint=f"http://127.0.0.1:{server.server_port}/santa-write.cgi"
 args=['stdbuf','-oL','-eL',str(vice/'src/xpet'),'-default','-model','4032','-directory',str(vice/'data'),'+sound','-petdiskmaxfw9',endpoint,'-petdiskmaxwrite9','-keybuf','load"add_1",9\\nrun\\nagent demo\\ntrain\\nbook\\nycycyeagent demo\\ndrum\\n-\\ny']
 with open('/tmp/pet-santa-rom.log','wb') as log:
  p=subprocess.Popen(args,stdout=log,stderr=subprocess.STDOUT,start_new_session=True)
  time.sleep(28)
  subprocess.run(['import','-window','root','/tmp/pet-santa-rom.png'])
  os.killpg(p.pid,signal.SIGTERM);p.wait(timeout=5)
 with sqlite3.connect(db) as conn: rows=conn.execute("select name,toy1,toy2,checks from child where name='AGENT DEMO'").fetchall()
 print("RESULT",rows,flush=True)
 assert rows==[('AGENT DEMO','DRUM','',0)],rows
 assert len([x for x in seen if x[0]=="PUT" and x[2]==200])==4,seen
 assert any(x[0]=='GET' and 'file=R_' in x[1] and x[2]==200 for x in seen),seen
 print("PASS: PET BASIC screen through actual CGI + SQLite + receipt",flush=True)

