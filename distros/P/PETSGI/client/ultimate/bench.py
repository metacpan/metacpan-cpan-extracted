#!/usr/bin/env python3
"""Isolated 6502 CPU cost for the two read paths, without network delays."""
import runpy
from pathlib import Path
test=runpy.run_path(str(Path(__file__).with_name('test-net.py')))
for n,http in [(116,False),(116,True),(257,False),(4096,False)]:
    p=test['Peer']()
    p.init()
    body=bytes(i%256 for i in range(n))
    header=test['header'](n)
    p.response=header+body
    p.get_http=(body,header)
    url=test['GET'] if n==116 else b'/uci/c64u/diagnostics?p=%d'%n
    start=p.cpu.processorCycles
    p.exchange(path=url,http=http,want=body)
    cycles=p.cpu.processorCycles-start
    print('06' if http else '03',n,cycles,'cycles', '%.2f ms @ 1 MHz'%(cycles/1000))
