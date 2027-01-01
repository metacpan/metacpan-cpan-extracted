#!/usr/bin/env python3
"""Check identical BASIC pages on the host and the cc65 6502 simulator.
Optional arguments name additional complete CGI-generated PRGs to accept.
Requires a C compiler, cl65 and sim65. Writes only to a scratch directory.
"""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

src = Path(__file__).resolve().parent
get = b'\xa1K$'
goto = b'\x89500'
row = b'\x99"\x93\x05PETSGI"'
branch = b'\x8bK$\xb2"Q"\xa7\x9e16408'


def word(n):
    return n.to_bytes(2, 'little')


def encode(lines):
    out = bytearray(word(0x801))
    for number, command in lines:
        out += word(0x801 + len(out) - 2 + 5 + len(command))
        out += word(number) + command + b'\0'
    return bytes(out) + b'\0\0'


def page(prints=(row,), read=get, actions=(branch,), jump=goto):
    return encode([(i+1, p) for i, p in enumerate(prints)] + [(500, read)] +
                  [(510+i, a) for i, a in enumerate(actions)] + [(600, jump)])


def cases():
    basic = page()
    yield True, basic
    yield True, page((row+b';', b'\x99""', b'\x99"\x12SANTA\x92"'))
    for i, k in enumerate(b'01234QBNP\r'):
        yield True, page(actions=(branch[:5]+bytes([k])+branch[6:9]+str(16384+3*i).encode(),))
    yield True, page(actions=(branch,)*12)
    yield True, encode([(0,row),(63997,get),(63998,branch),(63999,b'\x8963997')])
    # A page that fits exactly, plus a one-byte oversize variant.
    filler = [b'\x99"'+b'A'*32+b'"']*100
    count = 4096-len(page([row]+filler))-8
    for i in (0,1):
        full = page([row]+filler+[b'\x99"'+b'B'*(count+i)+b'"'])
        assert len(full) == 4096+i
        yield not i, full
    for n in range(len(basic)):
        yield False, basic[:n]
    for index in (0,1,2,3,-2,-1):
        changed = bytearray(basic)
        changed[index] ^= 1
        yield False, bytes(changed)
    yield False, basic+b'\0'
    yield False, basic[:2]+b'\xff\xff'+basic[4:]
    yield False, basic[:2]+word(0x801)+basic[4:]
    yield False, encode([(1,row),(2,get),(2,branch),(4,b'\x892')])
    yield False, encode([(1,row),(3,get),(2,branch),(4,b'\x893')])
    yield False, encode([(1,row),(2,get),(3,branch),(64000,b'\x892')])
    yield False, encode([(1,row),(2,get),(3,branch),(4,b'\x892'),(5,row)])
    yield False, page(prints=())
    yield False, page(prints=(b'\x99"NO CLEAR"',))
    for extra in (b'"',b'\x00',b'\x11',b'\x9d',b'\x80',b'"\x3a\x9e49152\x3a\x99"',b'A'*250):
        yield False, page(prints=(row,b'\x99"'+extra+b'"'))
    for bad in (get+b':',b'\xa1X$',b'\xa1K',row):
        yield False, page(read=bad)
    yield False, page(actions=())
    yield False, page(actions=(branch,)*13)
    for i in range(len(branch)):
        yield False, page(actions=(branch[:i]+b'\0'+branch[i+1:],))
    for addr in (b'16381',b'16385',b'16414',b'81920',b'49152',b'016384',b'16384:',b'16384+3'):
        yield False, page(actions=(branch[:9]+addr,))
    for target in (b'1',b'0500',b'499',b'501',b'66036',b'500:',b'500\0',b''):
        yield False, page(jump=b'\x89'+target)
    for filename in sys.argv[1:]:
        yield True, Path(filename).read_bytes()


runner = r'''
#include <stdio.h>
#include "profile.h"
static unsigned char buf[4097];
int main(void) {
    FILE *f = fopen("samples", "rb");
    unsigned char h[3];
    unsigned i = 0, n;
    if (!f) return 2;
    while (fread(h, 1, 3, f) == 3) {
        n = h[1] + 256u*h[2];
        if (n > sizeof buf || fread(buf, 1, n, f) != n) return 3;
        if (prg_valid(buf,n) != h[0]) {
            printf("Failed zero-based case %u\n", i);
            return 1;
        }
        ++i;
    }
    fclose(f);
    printf("PASS %u program checks\n", i);
    return i == TOTAL ? 0 : 4;
}
'''

with tempfile.TemporaryDirectory() as temp:
    work = Path(temp)
    for name in ('ascii.h','profile.h','profile.c'):
        shutil.copy(src/name, work)
    samples = list(cases())
    (work/'samples').write_bytes(b''.join(bytes([ok])+word(len(data))+data for ok,data in samples))
    (work/'runner.c').write_text(runner.replace('TOTAL', str(len(samples))))
    for cmd in (['cc','-std=c89','-Wall','-Wextra','-Werror','-o','check','runner.c','profile.c'],
                ['./check'],['cl65','-t','c64','-Oirs','-c','profile.c'],
                ['cl65','-t','sim6502','-Oirs','-o','check.6502','runner.c','profile.c'],
                ['sim65','check.6502']):
        subprocess.run(cmd,cwd=work,check=True)
