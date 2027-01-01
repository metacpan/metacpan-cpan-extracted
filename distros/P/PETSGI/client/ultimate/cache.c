/* Optional presentation cache. Access the standard REU register range only
 * after permission. Never reuse someone else's pages or trust stale lengths. */
#include <string.h>
#include <peekpoke.h>
#include "net.h"
#include "cache.h"

unsigned char cached, hits;
static unsigned size[8], sum[8];

static unsigned checksum(void)
{
    unsigned i, s=0x92;
    for (i=0;i<net_len;++i)
        s=((s<<5) | (s>>11)) ^ net_body[i];
    return s;
}
static void transfer(unsigned char slot, unsigned char cmd)
{
    /* Immediate DMA, bank 0. C64 is halted until the transfer finishes. */
    POKEW(0xdf02,(unsigned)net_body);
    POKEW(0xdf04,0xc000u+((unsigned)slot<<10));
    POKE(0xdf06,0);
    POKEW(0xdf07,net_len);
    POKE(0xdf09,0);
    POKE(0xdf0a,0);
    POKE(0xdf01,cmd);
}

void cache_clear(void)
{
    hits=0;
    memset(size,0,sizeof(size));
}

unsigned char cache_enable(void)
{
    unsigned char r;
    cache_clear();
    /* No DMA on open bus. Require unused-bit patterns of both REU registers. */
    if ((PEEK(0xdf09)&31)!=31 || (PEEK(0xdf0a)&63)!=63) return 0;
    r=PEEK(0xdf00);
    if ((r&0x0f)!=0 && (r&0x0f)!=1) return 0;
    /* Verify stash and fetch only inside the owner's designated region. */
    strcpy((char*)net_body,"UCI-REU");
    net_len=8;
    transfer(0,0x90);
    memset(net_body,0,8);
    transfer(0,0x91);
    cached=!memcmp(net_body,"UCI-REU",8);
    return cached;
}

unsigned char cache_read(unsigned page)
{
    unsigned char slot=(page-1)&7;
    if (!cached || page<1 || page>8 || !size[slot]) return 0;
    net_len=size[slot];
    memset(net_body,0,net_len);
    transfer(slot,0x91);
    net_body[net_len]=0;
    if (sum[slot]==checksum()) {
        if (hits<255) ++hits;
        return 1;
    }
    cached=0;
    cache_clear();
    return 0;
}

void cache_store(unsigned page)
{
    unsigned char slot=(page-1)&7;
    if (!cached || page<1 || page>8 || net_len<1 || net_len>768) return;
    sum[slot]=checksum();
    size[slot]=net_len;
    transfer(slot,0x90);
}
