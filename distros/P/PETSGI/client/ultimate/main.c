/* PETSGI Ultimate client. All executable code is local. Server text is
 * bounded and drawn directly in screen RAM, never interpreted as PETSCII. */
#include <stdio.h>
#include <stdlib.h>
#include <conio.h>
#include <string.h>
#include <peekpoke.h>
#include <time.h>
#include "net.h"
#include "cache.h"
#include "ascii.h"
/* With literal ASCII, uppercase format conversions carry the byte values
 * expected by the C64 cc65 runtime (normally PETSCII lowercase). */
typedef unsigned char byte;
#define WHITE 1
#define RED 10
#define BLUE 14
#define GREEN 13
#define GOLD 7
#define CYAN 3
#define INK 6
#define RETURN 13
#define DOWN 17
#define UP 145
#define STOP 3
#define ESC 27
#define BACK 95
#define SCREEN ((byte*)0x0400)
#define COLOR ((byte*)0xd800)

/* build.py changes the last character for the six direct launchers. */
static char launch[]="UCI-008/0";
static const char *const apps[]={"","hello","status","conference","santa","guestbook","diagnostics"};
static const char *const titles[]={"PETSGI","HELLO WORLD","LIVE STATUS","CONFERENCE","SANTA'S GOOD LIST","CHRISTMAS GUESTBOOK","UCI DIAGNOSTICS"};
static byte platform, app, running=1;
static char path[80], buf[81], post[161], receipt[26], id[10], rev[10];
static char form[3][25];
static char *rows[17], *col[8];
static byte nrows;
static unsigned page, pages;
static const char *device(void) {return platform?"C64 ULTIMATE":"C64 + ULTIMATE II+";}
static byte key(void)
{
    byte c=cgetc();
    if (c>=193 && c<=218) c-=128;
    if (c>='a' && c<='z') c-=32;
    return c;
}
static byte back(byte c) {return c=='B'||c==BACK||c==STOP||c==ESC||c=='Q';}
static void fill(byte y, byte ch, byte color)
{
    unsigned i=(unsigned)y*40;
    memset(SCREEN+i,ch,40); memset(COLOR+i,color,40);
}
static void put(byte x,byte y,byte color,const char *s)
{
    unsigned i=(unsigned)y*40+x;
    byte c;
    while (x<40 && (c=*s++)!=0) {
        if (c>='a' && c<='z') c-=32;
        c = (c>=64 && c<=90) ? c-64 : (c>=32 && c<=63 ? c : 32);
        SCREEN[i]=c | (color&128); COLOR[i++]=color&15; ++x;
    }
}
static void mid(byte y,byte color,const char *s)
{
    byte len=strlen(s);
    put(len<40?(40-len)/2:0,y,color,s);
}
static void notice(const char *msg)
{
    fill(22,32,WHITE); mid(22,GOLD,msg);
}
static void frame(const char *s)
{
    byte accent=app==4 ? GREEN : app==5 ? RED : CYAN;
    memset(SCREEN,32,1000); memset(COLOR,WHITE,1000);
    fill(0,160,accent); put(1,0,128|accent,"PETSGI  /  0.008");
    put(21,0,128|accent,device());
    mid(2,WHITE,s);
    fill(3,64,BLUE); fill(23,64,BLUE);
    mid(24,BLUE,"POWERED BY PERL PETSGI");
}
static void pause_msg(const char *s)
{
    notice(s); key();
}
static void failure(int code)
{
    if (code) sprintf(buf,"HTTP %D  -  PRESS A KEY",code);
    else sprintf(buf,"%.25S  PRESS A KEY",net_error);
    pause_msg(buf);
}
static void select_device(void)
{
    byte c;
    frame("WHICH MACHINE ARE YOU USING?");
    put(3,7,CYAN,"U   COMMODORE 64 ULTIMATE");
    put(3,10,GREEN,"C   C64 WITH ULTIMATE II+");
    mid(15,WHITE,"THIS LABEL APPEARS IN THE GUESTBOOK.");
    notice("U OR C TO SELECT     Q TO EXIT");
    while (1) {
        c=key();
        if (c=='U'||c=='C') {platform=c=='U';return;}
        if (c=='Q') {running=0;return;}
    }
}
static void makepath(const char *p)
{
    strcpy(path,platform?"/uci/c64u/":"/uci/c64/");
    strcat(path,apps[app]);
    if (p) {strcat(path,"?p="); strcat(path,p);}
}
static byte number(const char *s, byte limit)
{
    if (!*s || strlen(s)>limit) return 0;
    while (*s) { if (*s<'0'||*s>'9') return 0; ++s; }
    return 1;
}
/* No strtok: an empty toy field must not move its successor. */
static byte split(char *p)
{
    byte n=1;
    col[0]=p;
    while (*p) {
        if (*p=='|') {
            if (n>=8) return 0;
            *p=0; col[n++]=p+1;
        }
        ++p;
    }
    return n;
}
static byte parse(void)
{
    unsigned i,start=0;
    nrows=0;
    if (net_len<2 || net_len>768 || net_body[net_len-1]!=10) return 0;
    for (i=0;i<net_len;i++) {
        if (net_body[i]==10) {
            if (i-start>154 || nrows>=17) return 0;
            net_body[i]=0; rows[nrows++]=(char*)net_body+start; start=i+1;
        } else if (net_body[i]<32 || net_body[i]>126) return 0;
    }
    return split(rows[0]);
}
static byte fetch(const char *p)
{
    int status;
    makepath(p);
    notice("CONTACTING PETSGI.ORG ...");
    status=net_request(path,NULL,0);
    if (status!=200) {failure(status);return 0;}
    notice("");
    return 1;
}
static byte bad(void) {pause_msg("INVALID PAGE  -  PRESS A KEY");return 0;}
static byte read_page(byte list,byte hit)
{
    byte n;
    char arg[6];
    if (!hit) {
        utoa(page,arg,10);
        if (!fetch(arg)) return 0;
        if (app==3) cache_store(page);
    }
    n=parse();
    if (n!=4 || strcmp(col[0],list?"LIST":"TEXT")) return bad();
    n=list?1:2;
    if (!number(col[n],3) || !number(col[n+1],3)) return bad();
    page=atoi(col[n]); pages=atoi(col[n+1]);
    if (page<1 || page>pages || (list&&nrows>13)) return bad();
    return 1;
}
static void text_view(byte workshop)
{
    byte i,c,hit;
    unsigned old=page,ticks;
    page=1;
    for (;;) {
        if (workshop) frame("SANTA'S WORKSHOP"); else frame(titles[app]);
        ticks=(unsigned)clock();
        hit=app==3 && cache_read(page);
        if (workshop) {
            if (!fetch("workshop") || parse()!=4 || strcmp(col[0],"TEXT")) break;
            pages=1;
        } else if (!read_page(0,hit)) break;
        ticks=(unsigned)clock()-ticks;
        mid(4,GOLD,col[1]);
        for (i=1;i<nrows;i++) put(2,i+5,WHITE,rows[i]);
        sprintf(buf,"%U/%U   %S %U TICKS",page,pages,hit?"REU":"TCP",ticks);
        mid(21,CYAN,buf);
        notice(pages>1?"N NEXT   P PREV   R REFRESH   B BACK":"R REFRESH     B BACK");
        do {
            c=key();
            if (back(c) || c==RETURN) {page=old;return;}
            if (c=='R') {if (app==3) cache_clear();break;}
            if ((c=='N'||c==29) && page<pages) {++page;break;}
            if ((c=='P'||c==157) && page>1) {--page;break;}
        } while (1);
    }
    page=old;
}
static byte edit_line(byte y,byte field,byte required)
{
    byte c,limit=app==4?22:24;
    char *s=form[field];
    byte len=strlen(s);
    for (;;) {
        fill(y,32,WHITE); put(5,y,GREEN,s);
        SCREEN[40*y+5+len]=160;
        c=key();
        if (c==STOP||c==ESC||c==BACK) return 0;
        if (c==RETURN) {
            while (len && s[len-1]==' ') s[--len]=0;
            if (len || !required) break;
            notice("THIS FIELD IS REQUIRED");
        } else if (c==20) {if (len) s[--len]=0;}
        else if (c==19) {len=0; s[0]=0;}
        else if (len<limit && ((c>='A'&&c<='Z')||(c>='0'&&c<='9')||
                (c==' '&&len)||c=='.'||c=='-'||c==39)) {
            s[len++]=c; s[len]=0;
        }
    }
    fill(y,32,WHITE); put(5,y,WHITE,s);
    notice("RETURN NEXT   HOME CLEAR   STOP CANCEL");
    return 1;
}
static byte yes(void)
{
    byte c;
    do { c=key(); } while (c!='Y'&& c!='N' && !back(c));
    return c=='Y';
}
static byte saved(void)
{
    if (parse()!=2 || strcmp(col[0],"SAVED") || !number(col[1],9)) return 0;
    strcpy(id,col[1]);
    pause_msg("SAVED SUCCESSFULLY  -  PRESS A KEY");
    return 1;
}
static byte submit(byte check)
{
    int code;
    if (!fetch("nonce")) return 0;
    if (parse()!=2 || strcmp(col[0],"NONCE") || strlen(col[1])!=24 ||
        strspn(col[1],"abcdef0123456789")!=24) return bad();
    receipt[0]='r';strcpy(receipt+1,col[1]);
    if (app==5) sprintf(post,"SIGN,%U,%S",page,receipt+1);
    else sprintf(post,"%S,%S,%S,%U,%S",check?"CHECK":"SAVE",id,rev,page,receipt+1);
    if (!check) {
        byte i;
        for (i=0;i<3;i++) {strcat(post,",");strcat(post,form[i]);}
    }
    makepath(NULL);
    notice("SENDING ONCE ...");
    code=net_request(path,post,0);
    if (code==409) {pause_msg("409 CONFLICT - REOPEN FROM LIST");return 0;}
    if (code>=400 && code<500) {failure(code);return 0;}
    if (code==200 && saved()) return 1;
    /* A lost reply can follow a committed transaction. Never repeat POST. */
    makepath(receipt);
    mid(19,RED,"SAVE UNCERTAIN. DO NOT SIGN AGAIN.");
    mid(20,WHITE,"CHECK THE BROWSER BEFORE RETRYING.");
    for (;;) {
        notice("RETURN CHECK RECEIPT ONLY   B BACK");
        if (key()!=RETURN) return 0;
        notice("CHECKING RECEIPT ...");
        code=net_request(path,NULL,0);
        if (code==200 && saved()) return 1;
        mid(18,GOLD,"NO RECEIPT CONFIRMED");
    }
}
static byte editor(byte fresh)
{
    byte guest=app==5;
    if (fresh) {strcpy(id,"0"); strcpy(rev,"0"); memset(form,0,sizeof(form));}
    frame(guest?"SIGN THE GUESTBOOK":(fresh?"NEW LETTER TO SANTA":"EDIT THIS LETTER"));
    mid(5,RED,"PUBLIC DEMO - NO PRIVATE DETAILS");
    put(4,7,CYAN,guest?"NICKNAME":"FICTIONAL NAME");
    put(4,10,CYAN,guest?"GREETING":"TOY ONE");
    put(4,13,CYAN,guest?"SECOND LINE (OPTIONAL)":"TOY TWO");
    mid(17,BLUE,"A-Z  0-9  SPACE  .  '  -");
    if (!guest) mid(18,GOLD,"SAVING RESETS BOTH CHECKS");
    notice("RETURN NEXT   HOME CLEAR   STOP CANCEL");
    if (!edit_line(8,0,1)||!edit_line(11,1,guest)||!edit_line(14,2,0)) return 0;
    notice(guest?"SIGN PUBLIC GUESTBOOK?   Y / N":"SAVE THIS LETTER?   Y / N");
    return yes()?submit(0):0;
}
static void detail(void)
{
    char token[11];
    byte n,i,c,checks=0;
    for (;;) {
        frame(app==4?"NORTH POLE POST":"CHRISTMAS POSTCARD");
        token[0]='d';strcpy(token+1,id);
        if (!fetch(token)) return;
        n=parse();
        if (n!=7 || strcmp(col[0],app==4?"SANTA":"GUEST") || strcmp(id,col[1])) {bad();return;}
        if (app==4) {
            if (!number(col[2],9)||!number(col[3],1)) {bad();return;}
            strcpy(rev,col[2]); checks=col[3][0]-'0';
            for (i=0;i<3;i++) {
                if (strlen(col[4+i])>22) {bad();return;}
                strcpy(form[i],col[4+i]);
            }
            mid(6,GOLD,form[0]);
            mid(8,GREEN,"*   *   *");
            put(3,10,CYAN,"TOY 1"); put(11,10,WHITE,form[1]);
            put(3,12,CYAN,"TOY 2"); put(11,12,WHITE,form[2]);
            mid(16,GREEN,checks==2?"CHECKED TWICE - READY!":checks?"CHECKED ONCE":"AWAITING FIRST CHECK");
            notice(checks<2?"E EDIT    C CHECK    R REFRESH    B BACK":"E EDIT    R REFRESH    B BACK");
        } else {
            mid(6,GOLD,col[2]); mid(8,BLUE,"*   *   *");
            mid(10,WHITE,col[3]); mid(11,WHITE,col[4]);
            mid(15,GREEN,col[5]); mid(17,CYAN,col[6]);
            notice("R REFRESH    B BACK");
        }
        do {
            c=key();
            if (back(c)||c==RETURN) return;
            if (c=='R') break;
            if (app==4&&c=='E') {if (!editor(0)) return;break;}
            if (app==4&&c=='C'&&checks<2) {
                notice(checks?"CONFIRM SECOND CHECK?  Y / N":"CONFIRM FIRST CHECK?  Y / N");
                if (yes()&&!submit(1)) return;
                break;
            }
        } while (1);
    }
}
static void mark(byte i,byte on)
{
    byte c=on?128|GREEN:WHITE;
    char *p=rows[i]+strlen(rows[i])+1;
    char *q=p+strlen(p)+1;
    fill(5+i,on?160:32,c);
    put(1,5+i,c,on?">":" ");
    put(3,5+i,c,p);
    if (app==4) put(32,5+i,c,*q=='2'?"**":*q=='1'?"*-":"--");
    else put(29,5+i,c,q);
}
static void ledger(void)
{
    byte i,c,prev,sel=1;
    page=1;
    for (;;) {
        frame(titles[app]);
        if (!read_page(1,0)) return;
        if (sel>=nrows) sel=1;
        if (!number(col[3],9)) {bad();return;}
        sprintf(buf,"PAGE %U OF %U  /  %S %S",page,pages,col[3],app==4?"LETTERS":"GREETINGS");
        mid(4,CYAN,buf);
        if (nrows==1) mid(10,GREEN,"NO ENTRIES YET - PRESS A");
        for (i=1;i<nrows;i++) {
            if (split(rows[i])!=3 || !number(col[0],9) || strlen(col[1])>24 || strlen(col[2])>10) {bad();return;}
            mark(i,sel==i);
        }
        mid(19,BLUE,"UP/DOWN SELECT   RETURN OPEN   B BACK");
        mid(20,WHITE,"N NEXT    P PREVIOUS    R REFRESH");
        notice(app==4?"A ADD A LETTER    W WORKSHOP":"A SIGN THE GUESTBOOK");
        for (;;) {
            c=key();prev=sel;
            if (back(c)) return;
            if (c=='A') {if (editor(1)) {detail(); if (app==5) page=1;}break;}
            if (app==4 && c=='W') {text_view(1);break;}
            if (c==RETURN&&nrows>1) {strcpy(id,rows[sel]);detail();break;}
            if (c=='R') break;
            if ((c=='N'||c==29) && page<pages) {++page;sel=1;break;}
            if ((c=='P'||c==157) && page>1) {--page;sel=1;break;}
            if (nrows<2) continue;
            if (c==DOWN) sel=(sel+1<nrows)?sel+1:1;
            if (c==UP) sel=sel>1?sel-1:nrows-1;
            if (prev!=sel) {mark(prev,0);mark(sel,1);}
        }
    }
}
static void diagnostic_data(void)
{
    put(2,5,CYAN,"MODEL"); put(10,5,WHITE,*net_model?net_model:"UNKNOWN");
    put(2,7,CYAN,"IP"); put(10,7,WHITE,net_ip);
    put(2,9,CYAN,"TARGET");put(10,9,WHITE,net_http?"03 TCP     06 HTTP":"03 TCP");
    mid(19,BLUE,"T TCP TEST   H OPTIONAL HTTP TEST");
    mid(20,BLUE,"R RECONNECT   B BACK");
}
static byte probe(byte line,unsigned want,byte http)
{
    unsigned i,t;
    int code;
    char arg[6];
    if (want) {utoa(want,arg,10);makepath(arg);}
    else {
        app=1;makepath(NULL); app=6;
    }
    notice("CONTACTING PETSGI.ORG ...");
    t=(unsigned)clock();
    code=net_request(path,NULL,http);
    t=(unsigned)clock()-t;
    if (code!=200) {failure(code);return 0;}
    if (want) {
        if (net_len!=want) {bad();return 0;}
        for (i=0;i<want;++i) if (net_body[i]!=(byte)i) {bad();return 0;}
    } else if (net_len<5 || memcmp(net_body,"TEXT|",5)) {bad();return 0;}
    sprintf(buf,"%S %4U BYTES  %5U TICKS  PASS",http?"HTTP":"TCP ",net_len,t);
    fill(line,32,WHITE);mid(line,GREEN,buf);notice("");
    return 1;
}
static void diagnostics(void)
{
    byte c;
    for (;;) {
        frame(titles[6]); diagnostic_data();
        notice("H IS OPT-IN. USE TCP FIRST.");
        while (!back(c=key())) {
            if (c=='T') {
                fill(12,32,WHITE);fill(14,32,WHITE);fill(16,32,WHITE);
                if (probe(12,0,0)&&probe(14,257,0)) probe(16,4096,0);
            }
            if (c=='H') {
                if (!net_http) {notice("HTTP TARGET UNAVAILABLE");continue;}
                notice("OPTIONAL HTTP GET - PROCEED?  Y / N");
                if (yes()) probe(17,0,1);
                notice("");
            }
            if (c=='R') {
                if (!net_init()) failure(0);
                break;
            }
        }
        if (back(c)) return;
    }
}
static void option(void)
{
    if (cached) {cached=0;cache_clear();return;}
    frame("OPTIONAL CONFERENCE CACHE");
    mid(7,GOLD,"THIS OVERWRITES 8 KIB OF REU RAM");
    mid(9,RED,"BANK 0   $C000 - $DFFF");
    mid(13,WHITE,"USE DISPOSABLE REU DATA ONLY.");
    mid(15,WHITE,"THE REST OF THE CLIENT NEEDS NO REU.");
    notice("ENABLE AND OVERWRITE?   Y / N");
    if (yes()&&!cache_enable()) pause_msg("REU UNAVAILABLE - CACHE OFF. ANY KEY");
}
static void menu(void)
{
    byte i;
    app=0;
    frame("ULTIMATE  /  NETWORK APPLICATIONS");
    mid(5,BLUE,"*   PETSGI.ORG   *");
    for (i=1;i<=6;i++) {
        buf[0]='0'+i;buf[1]=0;
        put(6,5+2*i,GOLD,buf);
        put(10,5+2*i,i==4?GREEN:i==5?RED:WHITE,titles[i]);
    }
    mid(19,CYAN,"U C64 ULTIMATE    C C64 WITH II+");
    mid(20,BLUE,cached?"K REU CACHE ON    Q QUIT":"K REU CACHE OFF   Q QUIT");
    notice("1-6 SELECT    PUBLIC DATA ONLY");
}
int main(void)
{
    byte c,choice=launch[8],border=PEEK(0xd020),bg=PEEK(0xd021),charset=PEEK(0xd018);
    POKE(0xd020,0);POKE(0xd021,INK);POKE(0xd018,0x14);
    platform=1;
    while (1) {
        frame("DETECTING ULTIMATE NETWORK ...");
        if (net_init()) break;
        mid(6,RED,net_error);
        mid(9,WHITE,"ENABLE COMMAND INTERFACE IN MEMORY.");
        mid(11,WHITE,"CHECK NETWORK AND DHCP IN SETTINGS.");
        mid(14,CYAN,"NO MEATLOAF OR PC REQUIRED.");
        notice("R RETRY    Q QUIT");
        do { c=key(); } while (c!='R'&&c!='Q');
        if (c=='Q') {running=0;break;}
    }
    if (running) {
        for (c=0;net_model[c];c++)
            if (net_model[c]>='a'&&net_model[c]<='z') net_model[c]-=32;
        if (strstr(net_model,"C64U")||strstr(net_model,"64 ULTIMATE")) platform=1;
        else if (strstr(net_model,"1541")||strstr(net_model,"II+")||strstr(net_model,"U2+")) platform=0;
        else select_device();
    }
    while (running) {
        if (choice>'0'&&choice<='6') {c=choice;choice=0;}
        else {menu();c=key();}
        if (c=='Q'||c==STOP) break;
        if (c=='U'||c=='C') {platform=c=='U';cache_clear();}
        if (c=='K') option();
        if (c<'1'||c>'6') continue;
        app=c-'0';
        if (app<=3) text_view(0);
        else if (app<=5) ledger();
        else diagnostics();
    }
    clrscr();POKE(0xd020,border);POKE(0xd021,bg);POKE(0xd018,charset);
    return 0;
}
