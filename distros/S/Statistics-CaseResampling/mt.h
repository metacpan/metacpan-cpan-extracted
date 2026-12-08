#ifndef _S_CS_MATH_MT_H_
#define _S_CS_MATH_MT_H_

#if defined(_MSC_VER) && _MSC_VER < 1600
typedef unsigned __int32 uint32_t;
#elif (defined(__STDC_VERSION__) && __STDC_VERSION__ >= 199901L) \
   || (defined(_MSC_VER) && _MSC_VER >= 1600) \
   || defined(__linux__) || defined(__GLIBC__) || defined(__WIN32__) \
   || defined(__APPLE__) || defined(__FreeBSD__) || defined(__OpenBSD__) \
   || defined(__NetBSD__) || defined(__DragonFly__) || defined(__sun)
#include <stdint.h>
#elif defined(__osf__)
#include <inttypes.h>
#else
#include <sys/types.h>
#endif

enum { N = 624, M = 397 };

#if defined(_MSC_VER)
typedef unsigned __int64 cs_u64;
#else
typedef unsigned long long cs_u64;
#endif

struct mt {
    uint32_t mt[N];
    int mti;
    int auto_seeded;
    long pid;
};

struct mt *mt_setup(uint32_t seed);
struct mt *mt_setup_array(uint32_t *array, int n);
void mt_free(struct mt *self);
int mt_os_entropy(uint32_t *out, int nwords);
void mt_twist(struct mt *self);
uint32_t mt_genrand_int32(struct mt *self);
uint32_t mt_genrand_bounded(struct mt *self, uint32_t range);
double mt_genrand(struct mt *self);

#endif
