#ifndef PERL_MLDSA_ADAPTER_H
#define PERL_MLDSA_ADAPTER_H
#include <stdint.h>
#include <stddef.h>

#if defined(__GNUC__)
#pragma GCC visibility push(hidden)
#endif

enum pm_set { PM_44, PM_65, PM_87, PM_COUNT };
typedef struct pm_key pm_key;
enum { PM_SEED = 32 };

typedef struct {
    const uint8_t *data;
    size_t len;
} pm_bytes;

#ifdef PM_NATIVE
const char *pm_implementation(void);
#endif
void pm_wipe(void *, size_t);
void pm_free(pm_key *);
size_t pm_public_size(enum pm_set);
size_t pm_signature_size(const pm_key *);
enum pm_set pm_parameter_set(const pm_key *);
pm_bytes pm_public(const pm_key *);
const uint8_t *pm_seed(const pm_key *);

int pm_create(pm_key **out, enum pm_set set, int secret, pm_bytes input);
int pm_sign(const pm_key *, uint8_t *sig, size_t len,
            pm_bytes message, pm_bytes context, pm_bytes rnd);
int pm_verify(const pm_key *, pm_bytes sig, pm_bytes message,
              pm_bytes context, int *valid);
const char *pm_error(int);

#if defined(__GNUC__)
#pragma GCC visibility pop
#endif
#endif
