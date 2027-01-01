#!/usr/bin/env python3
"""Run the linked C64 transport on py65 with scripted UCI registers.

No network access. Requires cl65 and py65. The CPU executes both the
cc65 HTTP client and its actual ca65 FIFO driver. This is a protocol
fixture only, not firmware emulation or physical device evidence.
"""
from collections import deque
from pathlib import Path
import shutil
import subprocess
import tempfile

from py65.devices.mpu6502 import MPU


def compile_driver():
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        for name in ('net.c', 'net.h', 'ascii.h', 'xfer.h', 'xfer.s'):
            shutil.copy(Path(__file__).resolve().with_name(name), root)
        (root / 'run.c').write_text('''
#include "net.h"
char path[180], post[520];
unsigned char mode;
int main(void) {
    return net_request(path, mode==1 ? post : 0, mode==2);
}
''')
        subprocess.run(['cl65', '-t', 'c64', '-Oirs', '-Ln', 'driver.lbl',
                        '-o', 'driver.prg', 'run.c', 'net.c', 'xfer.s'],
                       cwd=root, check=True)
        labels = {name.removeprefix('._'): int(address, 16)
                  for _, address, name in
                  (l.split() for l in (root/'driver.lbl').read_text().splitlines())}
        return labels, (root/'driver.prg').read_bytes()


LABEL, PROGRAM = compile_driver()
GET = b'/uci/c64u/hello'
SIGN = b'/uci/c64/guestbook'
OK = b'00,OK'
HOK = b'000 OK'
HELLO = b'TEXT|hello|1|1\nHELLO\n'


def word(x):
    return int(x).to_bytes(2, 'little')


def header(n, status=200):
    return (f'HTTP/1.1 {status} OK\r\nCache-Control: no-store\r\n'
            f'content-LENGTH: {n}\r\n\r\n').encode()


class Peer:
    def __init__(self):
        self.signature = 0xc9
        self.commands = []
        self.pending = bytearray()
        self.data = deque()
        self.status = deque()
        self.state = self.aborts = self.stalls = 0
        self.sticky = False
        self.speed = 16667
        self.ram = bytearray(65536)
        self.cpu = MPU(memory=self)
        self.ram[2:4] = word(0x9000)
        start = int.from_bytes(PROGRAM[:2], 'little')
        self.ram[start:start+len(PROGRAM)-2] = PROGRAM[2:]
        # cc65's clock() calls RDTIM. The rest of the ROM isn't executed.
        self.ram[0xffde] = 0x60
        self.ram[LABEL['_BSS_RUN__']:LABEL['_BSS_RUN__']+LABEL['_BSS_SIZE__']] = bytes(LABEL['_BSS_SIZE__'])
        self.connected = False
        self.delay = self.max_write = 0
        self.fragment = 512
        self.http = self.ip = True
        self.model = b'C64 Ultimate'
        self.response = header(len(HELLO)) + HELLO
        self.get_http = (HELLO, header(len(HELLO)))
        self.wire = bytearray()
        self.custom = {}

    def dispatch(self, cmd):
        target = cmd[:2]
        if target in self.custom:
            return self.custom[target]
        if target == b'\x03\x01':
            return b'ULTIMATE-II NETWORK INTERFACE V1.0', OK
        if target == b'\x04\x28':
            assert cmd[2:] == b'\x00'
            return self.model, OK
        if target == b'\x06\x01':
            return (b'ULTIMATE HTTP TARGET V1.0', HOK) if self.http else (b'', b'21,UNKNOWN TARGET')
        if target == b'\x03\x02':
            return b'\x02', OK
        if target == b'\x03\x05':
            return (b'\xc0\xa8\x00\x64'+bytes(8) if cmd[2] == 1 and self.ip else bytes(12)), OK
        if target == b'\x03\x07':
            assert cmd == b'\x03\x07\x50\x00petsgi.org\x00' and not self.connected
            self.connected = True
            return b'\x08', OK
        if target == b'\x03\x11':
            assert cmd[2] == 8 and self.connected
            n = min(self.max_write or 512, len(cmd)-3)
            self.wire.extend(cmd[3:3+n])
            return word(n), OK
        if target == b'\x03\x10':
            assert cmd[2:] == b'\x08\x00\x02' and self.connected
            if self.delay:
                self.delay -= 1
                return b'\xff\xff', b'02,NO DATA: 11'
            if not self.response:
                self.connected = False
                return bytes(2), b'01,CONNECTION CLOSED BY HOST'
            b = self.response[:self.fragment]
            self.response = self.response[len(b):]
            return word(len(b))+b, OK
        if target == b'\x03\x09':
            assert self.connected and cmd[2:] == b'\x08'
            self.connected = False
            return b'', OK
        if target == b'\x06\x11':
            assert cmd[2:] == b'\x01http://petsgi.org'+GET
            return b'\x02', HOK
        if target == b'\x06\x32':
            assert cmd[2:] == b'\x02\xff'
            return self.get_http
        if target == b'\x06\x12':
            assert cmd[2:] == b'\x02'
            return b'', HOK
        raise AssertionError(cmd)

    def __getitem__(self, addr):
        if addr == 0xdf1c:
            if self.stalls:
                self.stalls -= 1
                return 0x10
            return self.state | (128 if self.data else 0) | (64 if self.status else 0)
        if addr == 0xdf1d:
            return self.signature
        if addr in (0xdf1e, 0xdf1f):
            q = self.data if addr == 0xdf1e else self.status
            assert q, 'FIFO overread'
            return q[0] if self.sticky and len(q) == 1 else q.popleft()
        assert not 0xdf00 <= addr <= 0xdfff, hex(addr)
        if addr == 0xa2:
            return (self.cpu.processorCycles // self.speed) & 255
        return self.ram[addr]

    def __setitem__(self, addr, value):
        if addr == 0xdf1d:
            assert not self.state
            self.pending.append(value)
        elif addr == 0xdf1c:
            if value == 1:
                assert not self.state
                cmd = bytes(self.pending)
                self.commands.append(cmd)
                data, status = self.dispatch(cmd)
                self.data, self.status = deque(data), deque(status)
                self.pending.clear()
                self.state = 0x20
                self.stalls = 2
            elif value == 2:
                assert self.state & 0x20
                assert self.sticky or not (self.data or self.status), 'premature ACK'
                self.state = 0
                self.data.clear()
                self.status.clear()
            elif value == 4:
                self.aborts += 1
                self.pending.clear()
                self.state = 0
            else:
                assert value == 8
        else:
            assert not 0xdf00 <= addr <= 0xdfff, hex(addr)
            self.ram[addr] = value

    def string(self, key):
        a = LABEL[key]
        return bytes(self.ram[a:self.ram.index(0, a)])

    def write(self, key, blob):
        a = LABEL[key]
        self.ram[a:a+len(blob)] = blob

    def call(self, name):
        cpu = self.cpu
        sp = self.ram[2:4]
        cpu.pc = LABEL[name]
        cpu.stPushWord(0x1ff)
        limit = cpu.processorCycles + 5_000_000
        while cpu.pc != 0x200:
            if cpu.pc == 0xffde:
                t = cpu.processorCycles // self.speed
                cpu.a, cpu.x, cpu.y = t & 255, t >> 8 & 255, t >> 16 & 255
            assert cpu.processorCycles < limit, (name, hex(cpu.pc))
            cpu.step()
        assert self.ram[2:4] == sp and cpu.sp == 255
        return cpu.a | (cpu.x << 8)

    def init(self):
        assert self.call('net_init') == 1, self.string('net_error')
        assert self.string('net_ip') == b'192.168.0.100'
        assert bool(self.ram[LABEL['net_http']]) == self.http
        assert self.string('net_model') == self.model[:39]

    def exchange(self, path=GET, post=None, http=False, code=200, want=HELLO):
        self.write('path', path+b'\0')
        self.write('mode', bytes([2 if http else int(post is not None)]))
        if post is not None:
            self.write('post', post+b'\0')
        result = self.call('main')
        err = self.string('net_error')
        assert result == code, (result, code, err)
        assert not self.connected
        expect = want if code else b''
        n = LABEL['net_len']
        assert self.ram[n:n+2] == word(len(expect))
        b = LABEL['net_body']
        assert self.ram[b:b+len(expect)+1] == expect+b'\x00'
        assert bool(err) == (not code), err


def test_commands():
    p = Peer()
    for n in (2, 3, 255, 256, 257, 511, 512, 513, 515):
        c = bytes(i % 256 for i in range(n))
        p.write('u_cmd', c)
        p.write('u_n', word(n))
        p.custom[c[:2]] = bytes(896), bytes(256)
        p.sticky = True
        assert p.call('u_step') == 0 and p.commands[-1] == c
        assert p.ram[LABEL['u_dlen']:LABEL['u_dlen']+2] == word(896)
        assert p.ram[LABEL['u_slen']:LABEL['u_slen']+2] == word(256)
    p.write('u_n', word(516))
    assert p.call('u_step') == 3
    p.write('u_n', word(2))
    p.speed = 400
    p.stalls = 100000
    assert p.call('u_step') == 2


def test_detect():
    p = Peer()
    p.signature = 255
    assert p.call('net_init') == 0 and not p.aborts and not p.commands
    p.signature, p.http, p.ip = 0x49, False, False
    assert p.call('net_init') == 0
    p.model, p.ip = b'Ultimate-II+', True
    p.init()
    p.exchange(http=True, code=0)
    p.exchange()
    assert not any(cmd[:2] == b'\x06\x11' for cmd in p.commands)


def test_tcp():
    p = Peer()
    p.init()
    p.max_write = 17
    p.fragment = 1
    p.delay = 2
    p.exchange()
    assert p.wire.startswith(b'GET /uci/c64u/hello HTTP/1.0\r\nHost: petsgi.org\r\n')
    assert p.wire.endswith(b'\r\n\r\n')
    for n in (257, 512, 513, 4096):
        p = Peer()
        p.init()
        body = bytes(i % 256 for i in range(n))
        p.response = header(n)+body
        p.exchange(b'/uci/c64/diagnostics?p='+str(n).encode(), want=body)
    p = Peer()
    p.init()
    post = b'SIGN|FICTION|HELLO|ABC123'
    p.response = header(10, 409) + b'ERROR|409\n'
    p.exchange(SIGN, post=post, code=409, want=b'ERROR|409\n')
    assert p.wire.startswith(b'POST '+SIGN+b' HTTP/1.0\r\n')
    assert p.wire.endswith(b'Content-Type: text/plain\r\nContent-Length: '+str(len(post)).encode()+b'\r\n\r\n'+post)
    assert p.wire.count(post) == 1
    p = Peer()
    p.init()
    p.max_write = 101
    p.exchange(SIGN, post=b'X'*160)
    assert p.wire.endswith(b'Content-Length: 160\r\n\r\n'+b'X'*160)


def test_rejections():
    for raw in (b'', b'bad\r\n\r\n', header(4)+b'abc', header(1)+b'ab',
                header(4097), header(65536), b'HTTP/1.0 200 OK\r\n\r\n',
                b'A'*1025, header(1).replace(b'1\r\n', b'1!\r\n')+b'X',
                header(0)[:-2]+b'Content-Length: 0\r\n\r\n',
                header(0)[:-2]+b'Transfer-Encoding: chunked\r\n\r\n',
                header(0)[:-2]+b'Content-Encoding: gzip\r\n\r\n',
                header(0)[:-2]+b'X: value\nline\r\n\r\n',
                header(0)[:-2]+b'FUZZ\x00: X\r\n\r\n'):
        p = Peer()
        p.init()
        p.response = raw
        p.exchange(SIGN, post=b'SIGN|TEST', code=0)
        assert p.wire.count(b'POST ') == 1
    p = Peer()
    p.init()
    p.exchange(GET+b'\r\nX: FOO', code=0)
    p.exchange(SIGN, post=b'X'*161, code=0)
    p.exchange(SIGN, post=b'SIGN|X\r\n', code=0)
    p.exchange(SIGN, post=b'', code=0)
    assert not p.wire
    for op, reply in ((7, (b'', b'84,UNRESOLVED HOST')), (0x11, (word(0), OK)),
                      (0x10, (word(65535), b'02,NO DATA: 9')),
                      (0x10, (word(42)+b'short', OK))):
        p = Peer()
        p.init()
        p.custom[bytes([3, op])] = reply
        p.exchange(code=0)


def test_read_timeout():
    p = Peer()
    p.init()
    p.delay = 100
    p.speed = 100
    p.exchange(code=0)
    assert p.string('net_error') == b'TCP READ TIMEOUT'


def test_http():
    p = Peer()
    p.init()
    p.exchange(http=True)
    assert p.commands[-1] == b'\x06\x12\x02'
    p.exchange(SIGN, http=True, code=0)
    p.get_http = (HELLO, header(len(HELLO))[:-2])
    p.exchange(http=True, code=0)
    assert p.commands[-1] == b'\x06\x12\x02'
    p.get_http = (b'', b'503 SERVICE UNAVAILABLE')
    p.exchange(http=True, code=0)
    assert p.commands[-1] == b'\x06\x12\x02'


if __name__ == '__main__':
    for test in (test_commands, test_detect, test_tcp, test_rejections, test_read_timeout, test_http):
        test()
        print('PASS', test.__name__, flush=True)
