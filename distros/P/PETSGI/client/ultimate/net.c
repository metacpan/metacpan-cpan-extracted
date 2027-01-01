/* PETSGI UCI client. One connection per request, no automatic replay.
 * All HTTP and UCI text is ASCII. The display layer handles PETSCII. */
#include <string.h>
#include <time.h>
#include "net.h"
#include "xfer.h"
#ifdef __CC65__
#include "ascii.h"
/* cc65 normally swaps CR and LF, even for raw hex string escapes. */
#pragma charmap (10, 10)
#pragma charmap (13, 13)
#endif

#ifdef PETSGI_LOADER
/* The URL editor accepts only an explicit host and path, without userinfo,
 * control characters, redirects or scheme changes. Other clients stay fixed. */
char prg_host[64], prg_authority[70];
unsigned prg_port;
#else
#define HOST "petsgi.org"
#endif
#define EOL "\x0d\x0a"
#define NETWORK 3
#define HTTP 6
#define OP_IDENTIFY 1
#define DATA_LIMIT 4096
#define HEADER_LIMIT 1024
#define PATH_LIMIT 160
#define WRITE_LIMIT 160

typedef unsigned char byte;

char net_error[40], net_model[40], net_ip[20];
byte net_http, net_body[DATA_LIMIT+1];
unsigned net_len;

byte u_cmd[515], u_data[896], u_status[257];
unsigned u_n, u_dlen, u_slen;

static byte ready, sock, opened;
static unsigned expected;

static byte fail(const char *why)
{
    /* Cleanup failures must not obscure the original error. */
    if (!net_error[0]) strcpy(net_error, why);
    return 0;
}

static void printable(char *dest, const byte *src, unsigned n)
{
    if (n > 39) n = 39;
    while (n-- && *src >= 32 && *src < 127) *dest++ = *src++;
    *dest = 0;
}

static unsigned pair(void)
{
    return u_data[0] | ((unsigned)u_data[1] << 8);
}

/* All commands here fit a single reply block. TCP asks for 512 bytes.
 * Even the optional HTTP target is restricted to a small Hello reply. */
static byte command(byte target, byte op, unsigned size)
{
    byte rc;
    u_cmd[0] = target;
    u_cmd[1] = op;
    u_n = size;
    rc = u_step();
    if (rc || u_slen > 256 || u_dlen > sizeof(u_data)) {
        u_cancel();
        return fail(rc == 2 ? "UCI TIMEOUT" : "UCI BLOCK ERROR");
    }
    u_status[u_slen] = 0;
    return 1;
}

static byte status_ok(void)
{
    if (u_slen >= 2 && u_status[0] == '0' && u_status[1] == '0' &&
        (u_status[2] == ',' || u_status[2] == '0' || u_slen == 2)) return 1;
    if (!net_error[0]) printable(net_error, u_status, u_slen);
    return fail("BAD UCI STATUS");
}

static byte network(byte op, unsigned n)
{
    return command(NETWORK, op, n) && status_ok();
}

/* Small decimal writer for interface addresses and Content-Length. */
static char *decimal(char *p, unsigned v)
{
    char temp[6];
    byte n = 0;
    do {
        temp[n++] = '0' + v % 10;
        v /= 10;
    } while (v);
    while (n) *p++ = temp[--n];
    *p = 0;
    return p;
}

byte net_init(void)
{
    byte i, n, j;
    char *p;
    net_error[0] = net_model[0] = net_ip[0] = 0;
    net_http = ready = 0;
    if (!u_signature()) return fail("ENABLE COMMAND INTERFACE");
    u_cancel(); /* discard stale host state only after checking signature */
    if (!network(OP_IDENTIFY, 2) || !u_dlen) return fail("NO NETWORK TARGET");

    /* Optional targets. Old builds can return UNKNOWN TARGET. Model is
     * diagnostic text only and does not choose the application profile. */
    u_cmd[2] = 0;
    if (command(4, 0x28, 3) && status_ok())
        printable(net_model, u_data, u_dlen);
    net_error[0] = 0;
    if (command(HTTP, OP_IDENTIFY, 2) && status_ok() && u_dlen >= 13 &&
        !memcmp(u_data, "ULTIMATE HTTP", 13)) net_http = 1;
    net_error[0] = 0;

    if (!network(2, 2) || u_dlen != 1) return fail("NO INTERFACE COUNT");
    n = u_data[0];
    if (n > 8) return fail("BAD INTERFACE COUNT");
    for (i = 0; i < n; ++i) {
        u_cmd[2] = i;
        net_error[0] = 0;
        if (!network(5, 3) || u_dlen != 12 || !u_data[0]) continue;
        p = net_ip;
        for (j = 0; j < 4; ++j) {
            if (j) *p++ = '.';
            p = decimal(p, u_data[j]);
        }
        ready = 1;
        return 1;
    }
    return fail("CHECK NETWORK OR DHCP");
}

static byte tcp_open(void)
{
#ifdef PETSGI_LOADER
    unsigned n = strlen(prg_host) + 1;
    u_cmd[2] = (byte)prg_port;
    u_cmd[3] = prg_port >> 8;
    memcpy(u_cmd+4, prg_host, n);
    if (!network(7, 4+n) || u_dlen != 1) return fail("TCP OPEN FAILED");
#else
    u_cmd[2] = 80;
    u_cmd[3] = 0;
    memcpy(u_cmd+4, HOST, sizeof(HOST)); /* DNS uses a terminated hostname */
    if (!network(7, 4+sizeof(HOST)) || u_dlen != 1) return fail("TCP OPEN FAILED");
#endif
    sock = u_data[0];
    opened = 1;
    return 1;
}

static void tcp_close(void)
{
    if (opened) {
        opened = 0;
        u_cmd[2] = sock;
        network(9, 3);
    }
}

/* The caller has placed n bytes after the command and socket ID.
 * Complete a short write using only the unsent suffix. Never start a
 * second HTTP exchange, including after an ambiguous POST. */
static byte send_bytes(unsigned n)
{
    unsigned sent;
    while (n) {
        u_cmd[2] = sock;
        if (!network(0x11, n+3) || u_dlen != 2) return fail("TCP WRITE FAILED");
        sent = pair();
        if (sent == 0 || sent > n) return fail("TCP WRITE COUNT");
        n -= sent;
        if (n) memmove(u_cmd+3, u_cmd+3+sent, n);
    }
    return 1;
}

static byte send_request(const char *path, const char *post)
{
    char *s = (char *)u_cmd+3;
    unsigned n = post ? strlen(post) : 0;
    /* PATH_LIMIT plus all literal headers and five decimal digits fits
     * in the 512-byte command payload. Send the body separately. */
    strcpy(s, post ? "POST " : "GET ");
    strcat(s, path);
#ifdef PETSGI_LOADER
    strcat(s, " HTTP/1.0" EOL "Host: ");
    strcat(s, prg_authority);
    strcat(s, EOL "User-Agent: PETSGI-UCI/0.008" EOL
        "Accept: application/octet-stream" EOL
        "Accept-Encoding: identity" EOL "Connection: close" EOL);
#else
    strcat(s, " HTTP/1.0" EOL "Host: " HOST EOL
        "User-Agent: PETSGI-UCI/0.008" EOL "Accept: text/plain" EOL
        "Accept-Encoding: identity" EOL "Connection: close" EOL);
#endif
    if (post) {
        strcat(s, "Content-Type: text/plain" EOL "Content-Length: ");
        decimal(s + strlen(s), n);
        strcat(s, EOL);
    }
    strcat(s, EOL);
    if (!send_bytes(strlen(s))) return 0;
    if (n) {
        memcpy(u_cmd+3, post, n);
        return send_bytes(n);
    }
    return 1;
}

static byte digit(char c)
{
    return c >= '0' && c <= '9';
}

/* The header is a private, NUL-terminated, mutable copy. Accept exactly
 * one decimal Content-Length. Reject folding and alternate framing. */
static int parse_header(char *s)
{
    int code;
    char *e, *field;
    byte have_length = 0;
#ifdef PETSGI_LOADER
    byte have_type = 0;
#endif
    /* Reject bare CR/LF even inside an otherwise ignored field. */
    for (e = s; *e; ++e) {
        if (*e == 13 && e[1] == 10) ++e;
        else if ((*e < 32 && *e != 9) || (byte)*e >= 127)
            return fail("BAD HTTP HEADER BYTE");
    }
    if (strncmp(s, "HTTP/1.", 7) || (s[7] != '1' && s[7] != '0') ||
        s[8] != ' ' || s[9] < '2' || s[9] > '5' || !digit(s[10]) ||
        !digit(s[11]) || (s[12] != ' ' && s[12] != 13))
        return fail("BAD HTTP STATUS");
    code = (s[9]-'0')*100 + (s[10]-'0')*10 + (s[11]-'0');
    e = strstr(s, EOL);
    if (!e) return fail("SHORT HTTP STATUS");
    while (1) {
        s = e+2;
        if (s[0] == 13 && s[1] == 10) break;
        e = strstr(s, EOL);
        if (!e) return fail("SHORT HTTP HEADER");
        *e = 0;
        field = s;
        while (*s && *s != ':') {
            if (*s <= 32 || (byte)*s >= 127) return fail("BAD HTTP HEADER");
            if (*s >= 'A' && *s <= 'Z') *s += 32;
            ++s;
        }
        if (field == s || *s != ':') return fail("BAD HEADER NAME");
        *s++ = 0;
        while (*s == ' ' || *s == 9) ++s;
        if (!strcmp(field, "content-length")) {
            if (have_length || !digit(*s)) return fail("BAD CONTENT LENGTH");
            have_length = 1;
            expected = 0;
            do {
                expected = expected*10 + (*s++ - '0');
                if (expected > DATA_LIMIT) return fail("BODY TOO LARGE");
            } while (digit(*s));
            while (*s == ' ' || *s == 9) ++s;
            if (*s) return fail("BAD CONTENT LENGTH");
#ifdef PETSGI_LOADER
        } else if (!strcmp(field, "content-type") && code == 200) {
            if (have_type++ || strcmp(s, "application/octet-stream"))
                return fail("EXPECTED A BASIC PROGRAM");
#endif
        } else if (!strcmp(field, "transfer-encoding") ||
                   !strcmp(field, "content-encoding")) {
            return fail("NEED PLAIN HTTP BODY");
        }
    }
    if (!have_length) return fail("MISSING CONTENT LENGTH");
#ifdef PETSGI_LOADER
    if (code == 200 && !have_type) return fail("MISSING PRG CONTENT TYPE");
#endif
    return code;
}

/* Accumulate a header across arbitrary TCP boundaries using the response
 * buffer as scratch. Body bytes are opaque, including CRLF and NULs. */
static int tcp_receive(void)
{
    unsigned n, used = 0;
    byte *p;
    int code = 0;
    clock_t started = clock();
    unsigned polls = 0;
    for (;;) {
        if (++polls > 8192 || clock() - started >= 30UL*CLOCKS_PER_SEC)
            return fail("TCP READ TIMEOUT");
        u_cmd[2] = sock;
        u_cmd[3] = 0;
        u_cmd[4] = 2; /* little-endian 512 */
        if (!command(NETWORK, 0x10, 5)) return 0;
        if (!strncmp((char *)u_status, "01", 2)) {
            opened = 0; /* peer EOF releases the handle */
            return fail("TRUNCATED HTTP REPLY");
        }
        if (!strcmp((char *)u_status, "02,NO DATA: 11")) continue;
        if (!status_ok() || u_dlen < 2) return fail("TCP READ FAILED");
        n = pair();
        if (!n || n > 512 || u_dlen != n+2) return fail("BAD TCP READ COUNT");
        p = u_data+2;
        while (!code && n) {
            if (used >= HEADER_LIMIT) return fail("HTTP HEADER TOO LARGE");
            if (!*p) return fail("NUL IN HTTP HEADER");
            net_body[used++] = *p++;
            --n;
            if (used >= 4 && net_body[used-1] == 10 &&
                !memcmp(net_body+used-4, EOL EOL, 4)) {
                net_body[used] = 0;
                code = parse_header((char *)net_body);
                if (!code) return 0;
            }
        }
        if (code) {
            if (n > expected-net_len) return fail("EXTRA HTTP BODY DATA");
            memcpy(net_body+net_len, p, n);
            net_len += n;
            if (net_len == expected) return code;
        }
    }
}

#ifndef PETSGI_LOADER
/* Optional comparison only. Avoid HEAD and never use the HTTP target to
 * send application writes. Keep the first response header under 255 bytes. */
static int hello_http(const char *path)
{
    byte h;
    int code = 0;
    if (!net_http) return fail("HTTP TARGET UNAVAILABLE");
    u_cmd[2] = 1;
    strcpy((char *)u_cmd+3, "http://" HOST);
    strcat((char *)u_cmd+3, path);
    if (!command(HTTP, 0x11, 3+strlen((char *)u_cmd+3)) || !status_ok() ||
        u_dlen != 1) return fail("HTTP CREATE FAILED");
    h = u_data[0];
    u_cmd[2] = h;
    u_cmd[3] = 0xff;
    if (command(HTTP, 0x32, 4)) {
        code = parse_header((char *)u_status);
        if (code) {
            if (expected != u_dlen || u_dlen > 512)
                code = fail("BAD HTTP TARGET LENGTH");
            else {
                net_len = u_dlen;
                memcpy(net_body, u_data, net_len);
            }
        }
    }
    u_cmd[2] = h;
    if (!command(HTTP, 0x12, 3) || !status_ok()) return 0;
    return code;
}

#endif

int net_request(const char *path, const char *post, byte use_http)
{
    const char *s;
    int code = 0;
    net_error[0] = net_body[0] = 0;
    net_len = 0;
    if (!ready || !u_signature()) return fail("CHECK COMMAND INTERFACE");
#ifdef PETSGI_LOADER
    if (post || use_http || !path || *path != '/' || strlen(path) > PATH_LIMIT)
#else
    if (!path || strncmp(path, "/uci/", 5) || strlen(path) > PATH_LIMIT)
#endif
        return fail("BAD PETSGI PATH");
    for (s = path; *s; ++s)
        if (*s <= 32 || (byte)*s >= 127 || *s == '#') return fail("BAD PATH BYTE");
    if (post) {
        if (!*post || strlen(post) > WRITE_LIMIT) return fail("BAD POST LENGTH");
        for (s = post; *s; ++s)
            if (*s < 32 || (byte)*s >= 127) return fail("BAD POST BYTE");
    }
#ifdef PETSGI_LOADER
    if (tcp_open()) {
#else
    if (use_http) {
        if (post || (strcmp(path, "/uci/c64u/hello") && strcmp(path, "/uci/c64/hello")))
            return fail("HTTP TARGET HELLO ONLY");
        code = hello_http(path);
    } else if (tcp_open()) {
#endif
        if (send_request(path, post)) code = tcp_receive();
        tcp_close();
    }
    if (!code) net_len = 0;
    net_body[net_len] = 0;
    return code;
}
