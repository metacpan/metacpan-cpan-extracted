/* PETSGI-UCI: bounded, read-only launcher for CGI-generated BASIC V2 pages.
 * The resident code and this buffer remain outside the BASIC workspace. */
#include <string.h>
#include "net.h"
#include "profile.h"
#include "ascii.h"
typedef unsigned char byte;
extern byte action;
extern unsigned end_addr;
extern void __fastcall__ emit(byte c);
extern byte getkey(void);
static char url[97], base[98], path[104];
static byte builtin, page, last;

static byte key(void)
{
    byte c=getkey();
    if (c>=193 && c<=218) c-=128;
    return c>='a' && c<='z' ? c-32 : c;
}
static void show(const char *s)
{
    byte c;
    while ((c=*s++)!=0) emit(c>='a' && c<='z'? c-32 : c);
}
static void line(const char *s) { show(s); emit(13); }
static void title(void)
{
    emit(142); emit(147); emit(159); emit(18);
    line(" PETSGI-UCI        BASIC V2     0.008 ");
    emit(146); emit(5); emit(13);
}
static void defaults(void)
{
    strcpy(prg_host,"petsgi.org");
    strcpy(prg_authority,prg_host);
    prg_port=80;
    strcpy(base,builtin?"/uci/c64u/prg":"/uci/c64/prg");
    page=0;
}
/* Accept http://host[:port]/path[?p=0..7]. PETSCII input folds to
 * lowercase. Do not inherit an earlier port or a half-entered URL. */
static byte choose(void)
{
    char *host=url, *slash, *colon, *q, *p;
    unsigned port=80, n, h;
    byte dest=0;
    if (!strncmp(host,"http://",7)) host+=7;
    slash=strchr(host,'/');
    if (!slash || slash==host || !slash[1]) return 0;
    h=slash-host;
    if (h>=sizeof(prg_authority)) return 0;
    colon=strchr(host,':');
    if (colon && colon>slash) return 0;
    n=colon?(unsigned)(colon-host):h;
    if (!n || n>=sizeof(prg_host)) return 0;
    for (p=host;p<host+n;++p)
        if (!((*p>='a'&&*p<='z')||(*p>='0'&&*p<='9')||
              *p=='.'||*p=='-')) return 0;
    if (colon) {
        port=0;
        for (p=colon+1;p<slash;++p) {
            if (*p<'0'||*p>'9'||port>6553 || (port==6553 && *p>'5')) return 0;
            port=port*10+*p-'0';
        }
        if (!port) return 0;
    }
    q=strchr(slash,'?');
    if (q) {
        if (strlen(q)!=4 || strncmp(q,"?p=",3) || q[3]<'0'||q[3]>'7') return 0;
        dest=q[3]-'0'; *q=0;
    }
    memcpy(prg_host,host,n); prg_host[n]=0;
    memcpy(prg_authority,host,h); prg_authority[h]=0;
    prg_port=port;
    strcpy(base,slash);
    page=dest;
    return 1;
}
static byte edit(void)
{
    byte c,n;
    for (;;) {
        title();
        line(" OPEN A PETSGI BASIC PAGE");
        line(" HTTP ONLY. TRUSTED SERVERS ONLY.");
        line(" HOST[:PORT]/PATH OR FULL HTTP URL");
        line(" FOLDS TO LOWERCASE. EXAMPLE:");
        emit(158); line(" PETSGI.ORG/UCI/C64/PRG?P=1");
        emit(5); line(""); line(" RETURN OPEN    STOP CANCEL    DEL");
        line(""); show("> ");
        n=0;
        for (;;) {
            c=key();
            if (c==3 || (c==13 && !n)) return 0;
            if (c==13) break;
            if (c==20) {if (n) {--n;emit(20);}continue;}
            if (n==sizeof(url)-1) continue;
            if ((c>='A' && c<='Z') || (c>='0' && c<='9') ||
                (c>=32 && c<=95 && strchr("./:-?=_",c))) {
                emit(c);
                /* Keep the conversion separate from the indexed store.
                 * cc65 2.19 miscompiles this as a compound expression. */
                if (c>='A' && c<='Z') c+=32;
                url[n]=c;
                ++n;
            }
        }
        url[n]=0;
        if (choose()) return 1;
        emit(13); line(" INVALID ADDRESS. PRESS A KEY."); key();
    }
}
static void target(void)
{
    strcpy(path,base);
    strcat(path,"?p=0");
    path[strlen(path)-1]='0'+page;
    emit(159); show(" HTTP://"); show(prg_authority); line(path); emit(5);
}
static byte connect(void)
{
    byte c;
    for (;;) {
        title(); line(" CHECKING ULTIMATE NETWORK ...");
        if (net_init()) return 1;
        emit(13); emit(158); line(net_error);
        emit(5); line(" CHECK THE COMMAND INTERFACE AND IP.");
        line(""); line(" R RETRY      Q QUIT");
        do { c=key(); } while (c!='R'&&c!='Q');
        if (c=='Q') return 0;
    }
}
static byte start(void)
{
    byte c;
    for (c=0;net_model[c];++c)
        if (net_model[c]>='a' && net_model[c]<='z') net_model[c]-=32;
    builtin=1;
    if (strstr(net_model,"1541")!=NULL || strstr(net_model,"II+")!=NULL ||
        strstr(net_model,"U2+")!=NULL) builtin=0;
    defaults();
    title();
    line(" LOAD AND RUN FROM PETSGI.ORG");
    emit(13); show(" IP  "); line(net_ip); emit(13);
    emit(158); line(" U   COMMODORE 64 ULTIMATE");
    line(" C   C64 WITH ULTIMATE-II+");
    emit(5); emit(13);
    line(builtin?" RETURN   OPEN C64 ULTIMATE":" RETURN   OPEN C64 + ULTIMATE-II+");
    line(" L        ENTER HTTP URL");
    line(" Q        QUIT TO BASIC");
    emit(13); emit(159);
    line(" PAGES RUN FROM RAM. NO DISK NEEDED.");
    line(" PLAIN HTTP. USE TRUSTED HOSTS ONLY.");
    for (;;) {
        c=key();
        if (c=='Q'||c==3) return 0;
        if (c=='L') {if (edit()) return 1;return 2;}
        if (c==13) return 1;
        if (c=='U'||c=='C') {builtin=c=='U';defaults();return 1;}
    }
}
void session(void)
{
    byte c;
    int status;
    end_addr=0;
    if (action==8) return;
    if (action==10) {
        if (!connect()) return;
        do { c=start(); } while (c==2);
        if (!c) return;
    } else if (action==9) {
        if (!edit()) page=last;
    } else page=action;
    for (;;) {
        title(); line(" FETCHING BASIC PROGRAM ..."); emit(13);
        target();
        status=net_request(path,0,0);
        if (status==200 && prg_valid(net_body,net_len)) {
            last=page;
            memcpy((void*)0x0801,net_body+2,net_len-2);
            end_addr=0x0801+net_len-2;
            return;
        }
        emit(13); emit(158);
        if (!status) line(net_error);
        else if (status==200) line(" REJECTED BASIC PROGRAM");
        else {
            show(" HTTP ");emit('0'+status/100);
            emit('0'+(status/10)%10); emit('0'+status%10); emit(13);
        }
        emit(13); emit(5); line(" R RETRY      B PETSGI MENU");
        line(" U OPEN URL   Q QUIT");
        do { c=key(); } while (c!='R'&&c!='B'&&c!='Q'&&c!='U');
        if (c=='Q') return;
        if (c=='B') defaults();
        if (c=='U'&&!edit()) defaults();
        if (c=='R'&&!connect()) return;
    }
}
