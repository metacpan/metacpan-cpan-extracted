#!/usr/bin/env python3
"""Compare a disposable upstream Bitfixer PHP server with PETSGI's CGI."""
import argparse, os, pathlib, shutil, subprocess, tempfile, urllib.request, urllib.error, re, base64, time
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--php', type=pathlib.Path, required=True, help='local copy of upstream Bitfixer petdisk.php')
args=parser.parse_args()
root=pathlib.Path(__file__).resolve().parents[1]
workspace=tempfile.TemporaryDirectory(prefix='petsgi-php-compare-')
base=pathlib.Path(workspace.name)
php=base/'php'
perl=base/'perl'
php.mkdir()
perl.mkdir()
shutil.copyfile(args.php,php/'petdisk.php')
driver=root/'cgi-bin/pet40/petdisk-max/petdisk.cgi'
for name,data in [('HELLO.PRG',b'\x01\x04HELLO'),('DISK.D64',b'Z'*2048),('NOTE.SEQ',b'ABC')]+[(f'FILE{i:03}.PRG',b'\x01\x04') for i in range(120)]:
    for d in (php,perl):
        (d/name).write_bytes(data)
count=0
container=None
def run_perl(method,q,body=b'',write=True):
    env={**os.environ,'REQUEST_METHOD':method,'QUERY_STRING':q,'CONTENT_LENGTH':str(len(body)),
         'CONTENT_TYPE':'application/octet-stream','SCRIPT_NAME':'/cgi-bin/pet40/petdisk-max/petdisk.cgi',
         'GATEWAY_INTERFACE':'CGI/1.1','SERVER_PROTOCOL':'HTTP/1.0','HTTP_ACCEPT':'*/*',
         'PETSGI_PETDISK_ROOT':str(perl),'PETSGI_PETDISK_WRITE':'1' if write else '0'}
    p=subprocess.run([str(driver)],env=env,input=body,capture_output=True,check=True)
    head,sep,d=p.stdout.partition(b'\r\n\r\n'); assert sep,(p.stdout,p.stderr)
    status=int(re.search(rb'Status: (\d+)',head).group(1)) if b'Status:' in head else 200
    m=re.search(rb'Content-Length: (\d+)',head,re.I)
    assert m and int(m.group(1))==len(d),(head,len(d))
    return status,d
def request(method,q,body=b''):
    req=urllib.request.Request(url+'?'+q,data=body if method=='PUT' else None,method=method)
    with urllib.request.urlopen(req,timeout=5) as res:
        return res.status,res.read()
def compare(method,q,body=b''):
    global count
    a=request(method,q,body); b=run_perl(method,q,body)
    assert a==b,(method,q,a[0],b[0],a[1][:120],b[1][:120])
    count+=1
    print('PASS',method,q,len(a[1]),flush=True)
try:
    container=subprocess.check_output(['docker','run','--rm','-d','-p','127.0.0.1::8080','-v',str(php)+':/test','-w','/test','alpine:3.22','sh','-c','apk add --no-cache php84 >/dev/null && exec php84 -S 0.0.0.0:8080 -t /test'],text=True).strip()
    port=subprocess.check_output(['docker','port',container,'8080/tcp'],text=True).strip().rsplit(':',1)[1]
    url='http://127.0.0.1:'+port+'/petdisk.php'
    for i in range(45):
        try:
            request('GET','file=HELLO.PRG&l=1');break
        except (OSError,urllib.error.URLError):time.sleep(1)
    else:raise RuntimeError('PHP server not ready')
    for q in ['d=1','d=1&p=0','d=1&p=1','d=1&p=2','d=1&p=3','d=1&p=4','file=hello.prg&l=1','file=TIME&l=1','file=HELLO.PRG&s=0&e=7','file=DISK.D64&s=510&e=1024']:
        compare('GET',q)
    assert re.fullmatch(rb'\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\n',request('GET','file=TIME')[1])
    assert re.fullmatch(rb'\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\n',run_perl('GET','file=TIME')[1])
    compare('PUT','f=SAVE.SEQ&n=1',b'ABC')
    compare('PUT','f=SAVE.SEQ&b64=1',base64.b64encode(b'\x00DEF'))
    compare('GET','file=SAVE.SEQ&s=0&e=7')
    compare('PUT','f=DISK.D64&u=1&s=510&e=513',b'XYZ')
    compare('GET','file=DISK.D64&s=508&e=515')
    assert (php/'DISK.D64').read_bytes()==(perl/'DISK.D64').read_bytes()
    assert (php/'SAVE.SEQ').read_bytes()==(perl/'SAVE.SEQ').read_bytes()
    compare('PUT','f=SAVE.SEQ&n=1',b'REPLACE')
    compare('GET','file=SAVE.SEQ&s=0&e=7')
    assert run_perl('PUT','f=SAVE.SEQ&n=1',b'NO',write=False)[0]==405
    assert run_perl('GET','op=create&f=SAVE.SEQ')[0]==405
    assert run_perl('GET','file=../php/petdisk.php')[0]==400
    assert (perl/'SAVE.SEQ').read_bytes()==b'REPLACE'
    print(f'{count} exact wire body/status comparisons, TIME format, state and security checks passed')
finally:
    if container:subprocess.run(['docker','stop',container],stdout=subprocess.DEVNULL,check=False)
