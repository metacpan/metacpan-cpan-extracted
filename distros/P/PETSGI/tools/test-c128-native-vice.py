#!/usr/bin/env python3
"""Stock VICE native C128 screens, local cache, BASIC 7 and read-only REU.
Local disk and isolated synthetic REU, not a firmware/hardware test."""
import os, re, socket, subprocess, sys, time, signal
from pathlib import Path
base=Path(sys.argv[1]).resolve()
base.mkdir(parents=True,exist_ok=True)
root=Path(__file__).resolve().parents[1]
rom=os.environ["VICE_ROM_PATH"]
subprocess.run(["perl","-Ilib","tools/make-c128-vice-fixture.pl",str(base)],cwd=root,check=True)

def call(s,cmd):
    s.sendall((cmd+"\n").encode())
    out=b""
    while True:
        try:
            b=s.recv(65536)
            if not b: break
            out+=b
        except TimeoutError: break
    return out.decode(errors="replace")

def screen(s,mode):
    call(s,"bank "+("vdc" if mode==80 else "cpu"))
    raw=call(s,"m 0000 07cf" if mode==80 else "m 0400 07e7")
    values=[]
    for line in raw.splitlines():
        m=re.search(r">C:[0-9a-fA-F]{4} +((?:[0-9a-fA-F]{2} +){1,16})",line)
        if m: values.extend(int(x,16)&127 for x in m.group(1).split())
    return "\n".join("".join(chr(v+64) if 1<=v<=26 else chr(v) if 32<=v<=126 else "?"
                         for v in values[i:i+mode]).rstrip() for i in range(0,len(values),mode))

def run(program,mode,reu=False):
    label=f"{program}-{mode}"+("-reu" if reu else "")
    c64=program.startswith('C64')
    ext='d64' if c64 else 'd71'
    disk=base/(label+"."+ext)
    disk_cmd=["c1541","-format","FIXTURE,01",ext,str(disk),"-write",str(base/program),program]
    if program in ("ADD","EDIT","CHECK"):
        (base/"REPLY").write_bytes(b"200\r")
        disk_cmd+=["-write",str(base/"RECEIPT"),"receipt","-write",str(base/"REPLY"),"reply"]
    subprocess.run(disk_cmd,check=True)
    with socket.socket() as listener:
        listener.bind(("127.0.0.1",0)); port=listener.getsockname()[1]
    cmd=["xvfb-run","-a","x64sc" if c64 else "x128","-default"]
    if not c64: cmd += [f"-{mode}col"]
    cmd += ["-directory",rom,
         "-warp","+sound","-drive8type","1541" if c64 else "1571","-drive8truedrive","-8",str(disk),
         "-autostart",f"{disk}:{program}","-remotemonitor","-remotemonitoraddress",f"ip4://127.0.0.1:{port}"]
    if reu:
        image=base/"fixture.reu"
        image.write_bytes(b"".join(bytes([i+1])*65536 for i in range(4)))
        cmd+=["-reu","-reusize","256","-reuimage",str(image),("-reuimagerw" if program=="REUWRITE" else "+reuimagerw")]
    else: cmd+=["+reu"]
    log=base/(label+".log")
    with log.open("w") as fd:
        proc=subprocess.Popen(cmd,stdout=fd,stderr=subprocess.STDOUT,start_new_session=True)
        def monitor():
            s=socket.create_connection(("127.0.0.1",port),3);s.settimeout(.25);return s
        def key(value):
            with monitor() as s:
                call(s,"keybuf "+value);s.sendall(b"g\n")
            time.sleep(1.5)
        def expect(name, *strings, pattern=None):
            for _ in range(20):
                with monitor() as s:
                    t=screen(s,mode)
                    if all(v in t for v in strings) and (not pattern or re.search(pattern,t)):
                        (base/(label+"-"+name+".txt")).write_text(t+"\n")
                        call(s,'screenshot "'+str(base/(label+"-"+name+".png"))+'" 2')
                        s.sendall(b"g\n")
                        return
                    s.sendall(b"g\n")
                time.sleep(.75)
            (base/(label+"-FAIL.txt")).write_text(t+"\n")
            raise AssertionError(label+" "+name+":\n"+t)
        def mark_static_title():
            with monitor() as s:
                call(s,"bank "+("vdc" if mode==80 else "cpu"))
                call(s,"> 0000 2e" if mode==80 else "> 0400 2e")
                if c64:
                    # Third row is unselected and must not be repainted on movement.
                    call(s,"> 0540 2e")
                s.sendall(b"g\n")
        def expect_c64_selection(selected):
            with monitor() as s:
                call(s,"bank cpu")
                for i,addr in enumerate(("04f0","0518")):
                    raw=call(s,f"m {addr} {addr}")
                    match=re.search(r">C:[0-9a-fA-F]{4} +([0-9a-fA-F]{2})",raw)
                    assert match and bool(int(match.group(1),16)&128)==(i==selected),raw
                s.sendall(b"g\n")
        try:
            for _ in range(175):
                if "AUTOSTART: Done." in log.read_text(errors="replace"): break
                if proc.poll() is not None: raise RuntimeError(log)
                time.sleep(.2)
            else: raise TimeoutError(log)
            time.sleep(1.5)
            if program=="SANTA":
                expect("initial","ABIGAIL","TOY 1: SNOW GLOBE","CACHE")
                mark_static_title()
                key(r"\x11");expect("down","TOY 1: DOLL HOUSE",pattern=r"^\.")
                key(r"\x91");expect("up","TOY 1: SNOW GLOBE",pattern=r"^\.")
                key("n");expect("next","PAGE 2","CACHE 1 - 2",pattern=r"^\.")
                key("p");expect("previous","ABIGAIL","TOY 1: SNOW GLOBE",pattern=r"^\.")
                key("f");expect("search","FIND NAME OR NICKNAME")
                key("BRETT\\n");expect("found","TOY 1: COMMODORE 64","TOY 2: 1541 DISK DRIVE")
            elif program=="GUEST":
                expect("initial","VISITOR 20","MERRY CHRISTMAS","C128 / MEATLOAF")
                mark_static_title()
                key(r"\x11");expect("down","> VISITOR 19",pattern=r"^\.")
                key(r"\x91");expect("up","> VISITOR 20",pattern=r"^\.")
                key("n");expect("next","VISITOR 12","PAGE 2",pattern=r"^\.")
                key("f");expect("search","FIND NAME OR NICKNAME")
                key("VISITOR 07\\n");expect("found","VISITOR 07","FROM C128")
            elif program in ("C64SANTA","C64GUEST"):
                expect("initial", "NORTH POLE" if program=="C64SANTA" else "GUESTBOOK", "POWERED BY PERL PETSGI")
                mark_static_title()
                key(r"\x11");expect("down", "ANNA" if program=="C64SANTA" else "VISITOR 19",pattern=r"(?m)^\.(?:NNE|ISITOR 18)")
                expect_c64_selection(1)
                key(r"\x91");expect("up", "ABIGAIL" if program=="C64SANTA" else "VISITOR 20",pattern=r"(?m)^\.(?:NNE|ISITOR 18)")
                expect_c64_selection(0)
            elif program=="LETTER":
                expect("letter","SPECIAL DELIVERY","DEAR SANTA","MY NAME IS ANNA","TOY 1: DOLL HOUSE","CHECK 1","CHECK 2")
            elif program=="WORKSHOP":
                expect("workshop","GOOD CHILDREN","TOYS ASSIGNED","CHRISTMAS READINESS","MERRY CHRISTMAS")
            elif program=="ADD":
                expect("prompt","ADD A CHILD","CHILD NAME")
                key("VIXEN\\nTRAIN\\nBOOK\\n");expect("confirm","SAVE THIS LETTER?","Y CONFIRM")
                key("y");expect("receipt","LOCAL SANTA RECEIPT")
            elif program=="EDIT":
                expect("prompt","EDIT LETTER TO SANTA","ANNA")
                key("\\n\\n\\n");expect("confirm","SAVE THIS LETTER?","Y CONFIRM")
                key("y");expect("receipt","LOCAL SANTA RECEIPT")
            elif program=="CHECK":
                expect("prompt","CHECKING IT TWICE","Y CONFIRM")
                key("y");expect("receipt","LOCAL SANTA RECEIPT")
            elif program=="BENCH":
                expect("result","PROGRAM FREE","VARIABLE FREE AFTER","HITS 240",
                       "2 MHZ TICKS" if mode==80 else "2 MHZ: 80 COL ONLY")
            elif program=="REUWRITE":
                expect("prompt","DISPOSABLE IMAGE ONLY")
                key("y");expect("result","PASS 4 BANK WRITE AND RESTORE")
            else:
                expect("prompt","NO REU CONTENTS ARE WRITTEN")
                key("y")
                if reu:
                    expect("result","READ OK SUM 16","READ OK SUM 32","READ OK SUM 48","READ OK SUM 64")
                    assert image.read_bytes()==b"".join(bytes([i+1])*65536 for i in range(4))
                else:
                    expect("result",pattern=r"NO REPEATABLE DMA|DMA ERROR")
            with monitor() as s:s.sendall(b"quit\n")
            proc.wait(timeout=8)
            if program=="REUWRITE":
                assert image.read_bytes()==b"".join(bytes([i+1])*65536 for i in range(4))
            if program in ("ADD","EDIT","CHECK"):
                out=base/(label+".seq")
                subprocess.run(["c1541",str(disk),"-read","write",str(out)],check=True)
                pat=(rb"SAVE,0,0,1,[A-F0-9]{24},VIXEN,TRAIN,BOOK\r" if program=="ADD" else rb"SAVE,1,1,1,[A-F0-9]{24},ANNA,DOLL HOUSE,SKATES\r" if program=="EDIT" else rb"CHECK,2,1,1,[A-F0-9]{24}\r")
                assert re.fullmatch(rb"M POST\rH CONTENT-TYPE: APPLICATION/OCTET-STREAM\rB "+pat+
                                    rb"S\rSTATUS\r",out.read_bytes()),out.read_bytes()
            print("PASS",label,flush=True)
        finally:
            if proc.poll() is None: os.killpg(proc.pid,signal.SIGTERM)

cases=[(p,m,False) for m in (40,80) for p in ("SANTA","GUEST","BENCH","LETTER","WORKSHOP","ADD","EDIT","CHECK")]
cases += [("C64SANTA",40,False),("C64GUEST",40,False),("REU",40,False),("REU",40,True),("REU",80,True),("REUWRITE",40,True),("REUWRITE",80,True)]
for p,m,r in cases:
    if len(sys.argv)==2 or p in sys.argv[2:]:
        run(p,m,r)
print("Evidence:",base)
