/* PETSGI-UCI uses a small, closed subset of BASIC V2. HTTP framing and
 * a correct load address alone cannot establish that a PRG is a page. */
#include "profile.h"
#ifdef __CC65__
#include "ascii.h"
#endif

typedef unsigned char byte;
#define LOAD 0x0801u
#define BAD_NUMBER 65535u

static unsigned word(const byte *p)
{
    return p[0] | ((unsigned)p[1] << 8);
}

/* Canonical BASIC line number or SYS address. Reject before multiplying
 * to give 16-bit and wider compilers exactly the same overflow behavior. */
static unsigned decimal(const byte *p, byte n)
{
    unsigned value = 0;
    if (!n || n > 5 || *p == '0') return BAD_NUMBER;
    while (n--) {
        if (*p < '0' || *p > '9' || value > 6399u) return BAD_NUMBER;
        value = value * 10u + (*p++ - '0');
    }
    return value;
}

/* PRINT"literal" with an optional final semicolon. No embedded quotes,
 * cursor movement or other tokens. The first page row clears the screen. */
static byte print_line(const byte *p, byte n, byte first)
{
    byte ch;
    if (p[n-1] == ';') --n;
    if (n < 3 || p[1] != '"' || p[n-1] != '"' || (first && p[2] != 147))
        return 0;
    p += 2;
    n -= 3;
    while (n--) {
        ch = *p++;
        if (ch >= 32 && ch <= 95 && ch != '"') continue;
        if (ch == 147 || ch == 18 || ch == 146) continue;
        if (ch == 5 || ch == 28 || ch == 30 || ch == 31 ||
            ch == 129 || ch == 144 || (ch >= 149 && ch <= 156) ||
            ch == 158 || ch == 159) continue;
        return 0;
    }
    return 1;
}

/* IF K$="X" THEN SYS n. Only the ten resident JMP slots are callable. */
static byte action(const byte *p, byte n)
{
    unsigned addr;
    byte key;
    if (n != 14 || p[0] != 0x8b || p[1] != 'K' || p[2] != '$' ||
        p[3] != 0xb2 || p[4] != '"' || p[6] != '"' || p[7] != 0xa7 ||
        p[8] != 0x9e) return 0;
    key = p[5];
    if (key != 13 && !(key >= 'A' && key <= 'Z') &&
        !(key >= '0' && key <= '9')) return 0;
    addr = decimal(p+9, 5);
    return addr >= 16384u && addr <= 16411u && (addr-16384u) % 3u == 0;
}

byte prg_valid(const byte *data, unsigned len)
{
    unsigned pos = 2, next, last, number, prev = 0, get = 0;
    const byte *p;
    byte size, keys = 0;
    if (!data || len < 4 || len > 4096 || word(data) != LOAD) return 0;
    last = len - 2;
    if (word(data + last)) return 0;
    while (last - pos >= 6) {
        /* Four header bytes, a nonempty command and one zero terminator.
         * Map each absolute link to its offset in the incoming PRG. */
        next = word(data + pos);
        if (next < LOAD) return 0;
        next = next - LOAD + 2;
        if (next < pos + 6 || next > last || next - pos > 255 ||
            data[next-1]) return 0;
        number = word(data + pos + 2);
        if (number > 63999u || (pos != 2 && number <= prev)) return 0;
        p = data + pos + 4;
        size = (byte)(next - pos - 5);
        if (!get) {
            if (*p == 0x99) {
                if (!print_line(p,size,pos == 2)) return 0;
            } else {
                if (pos == 2 || size != 3 || *p != 0xa1 ||
                    p[1] != 'K' || p[2] != '$') return 0;
                get = number;
            }
        } else if (*p == 0x89) {
            /* GOTO must be last and loop back to GET K$. */
            return keys && next == last && decimal(p+1,size-1) == get;
        } else {
            if (++keys > 12 || !action(p,size)) return 0;
        }
        prev = number;
        pos = next;
    }
    return 0;
}
