#ifndef UCI_CACHE_H
#define UCI_CACHE_H
extern unsigned char cached, hits;
void cache_clear(void);
unsigned char cache_enable(void);
unsigned char cache_read(unsigned page);
void cache_store(unsigned page);
#endif
