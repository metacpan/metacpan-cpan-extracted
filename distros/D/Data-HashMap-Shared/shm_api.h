#ifndef SHM_API_H
#define SHM_API_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SHM_API_VERSION 6u
#define SHM_API_LAYOUT_VERSION 10u
#define SHM_API_DEFAULT_TIMEOUT_MS 5000u
#define SHM_API_DEFAULT_TTL UINT32_MAX

typedef struct ShmMapping ShmMapping;
typedef struct ShmTable ShmTable;
typedef struct ShmCtx ShmCtx;

typedef enum {
    SHM_OK = 0,
    SHM_MISS,
    SHM_TOO_LARGE,
    SHM_INCOMPATIBLE,
    SHM_CORRUPT,
    SHM_TIMEOUT,
    SHM_AGAIN,
    SHM_INVALID,
    SHM_NOMEM,
    SHM_IO,
    SHM_READONLY,
    SHM_EXISTS,
    SHM_STALE
} ShmStatus;

typedef enum {
    SHM_WRITER_NONE = 0,
    SHM_WRITER_LIVE,
    SHM_WRITER_DEAD,
    SHM_WRITER_RECYCLED
} ShmWriterState;

typedef enum {
    SHM_II = 3,
    SHM_IS = 6,
    SHM_SI = 9,
    SHM_SS = 10
} ShmVariant;

enum {
    SHM_ATTACH_READONLY = 1u << 0,
    SHM_ATTACH_EXPECT_INODE = 1u << 1,
    SHM_ATTACH_OBSERVE = 1u << 2
};

typedef struct {
    uint32_t flags;
    uint32_t legacy_shards;
    uint64_t expected_dev;
    uint64_t expected_ino;
} ShmAttachOptions;

/* The variant selects either integer or {bytes, size, utf8}. */
typedef struct {
    int64_t integer;
    const void *bytes;
    size_t size;
    uint32_t utf8;
} ShmValue;

uint32_t shm_api_version(void);

/* Link one copy of shm_api.c per process, never beside the Perl module.
 * Attach existing files. Zero options attach a live read/write map.
 * SHM_ATTACH_READONLY gives a PROT_READ view of a frozen map. SHM_ATTACH_OBSERVE
 * gives a PROT_READ view of any map whose reads never write, lock or recover:
 * they retry until the lane deadline (SHM_TIMEOUT) and return SHM_STALE for a
 * dead writer's update. The caller releases an owned mapping or table.
 * After an attach, fork children must exec before using the API. */
ShmStatus shm_attach(const char *path, ShmVariant variant, const ShmAttachOptions *options,
                     ShmMapping **out);
ShmStatus shm_attach_sharded(const char *prefix, ShmVariant variant,
                             const ShmAttachOptions *options, ShmTable **out);
void shm_detach(ShmMapping *map);
void shm_table_free(ShmTable *table);
uint32_t shm_table_shards(const ShmTable *table);

/* Keep the table alive during this call. On success, release the owned
 * mapping with shm_detach, even if the table has already been freed. */
ShmStatus shm_route(const ShmTable *table, ShmValue key, ShmMapping **out);

/* The table owns the returned mapping and must stay alive through its last use. */
ShmStatus shm_route_borrowed(const ShmTable *table, ShmValue key, ShmMapping **out);

/* The shard index a key routes to, and a shard by index; the table owns the
 * mapping shm_table_shard returns, as with shm_route_borrowed. */
ShmStatus shm_route_index(const ShmTable *table, ShmValue key, uint32_t *idx);
ShmStatus shm_table_shard(const ShmTable *table, uint32_t idx, ShmMapping **out);

/* The device and inode the mapping was attached at: a different stat() of the
 * path means the file was replaced. */
ShmStatus shm_mapping_file(const ShmMapping *map, uint64_t *dev, uint64_t *ino);

/* Each lane uses its own context serially. Zero selects the default lock-wait
 * budget. A context pins every mapping it uses until it is freed. */
ShmCtx *shm_ctx_new(uint32_t timeout_ms);
/* Set the lock-wait budget for subsequent calls on this lane. Zero restores
 * its creation budget. A negative budget or NULL ctx returns SHM_INVALID
 * without changing the budget. Otherwise returns SHM_OK. */
ShmStatus shm_ctx_set_timeout_ns(ShmCtx *ctx, int64_t timeout_ns);
void shm_ctx_free(ShmCtx *ctx);
/* Release an idle lane's reader slots and mapping pins. SHM_AGAIN indicates
 * a held writer or an active guard. Recovery of a stuck lane requires exit. */
ShmStatus shm_ctx_release_all(ShmCtx *ctx);
size_t shm_ctx_slots_in_use(const ShmCtx *ctx);
uint64_t shm_writer_registry_overflows(void);

/* SHM_TOO_LARGE also covers oversized byte keys and values, and exhausted
 * table or arena capacity during insertion. For a short output buffer,
 * shm_get_copy reports the required size through out_len. Integer results
 * are native int64_t. out_len and out_utf8 may be NULL. */
ShmStatus shm_get_copy(ShmCtx *ctx, ShmMapping *map, ShmValue key, void *out,
                       size_t out_cap, size_t *out_len, uint32_t *out_utf8);
ShmStatus shm_exists(ShmCtx *ctx, ShmMapping *map, ShmValue key);
/* A ttl of 0 is permanent and SHM_API_DEFAULT_TTL takes the map default;
 * any other ttl needs a TTL-enabled map. */
ShmStatus shm_put_ttl(ShmCtx *ctx, ShmMapping *map, ShmValue key, ShmValue value,
                      uint32_t ttl);
/* Insert only if the key is absent or expired; SHM_EXISTS if it is live. */
ShmStatus shm_add_ttl(ShmCtx *ctx, ShmMapping *map, ShmValue key, ShmValue value,
                      uint32_t ttl);
ShmStatus shm_incr_by(ShmCtx *ctx, ShmMapping *map, ShmValue key, int64_t delta,
                      int64_t *out);
/* SHM_MISS means the key is absent or its value differs from expected. */
ShmStatus shm_cas_i64(ShmCtx *ctx, ShmMapping *map, ShmValue key,
                      int64_t expected, int64_t desired);
ShmStatus shm_delete(ShmCtx *ctx, ShmMapping *map, ShmValue key);

/* The write lock as the lock paths judge it, at one instant. SHM_WRITER_DEAD:
 * its holder has exited. SHM_WRITER_RECYCLED: it holds this process's pid but
 * no thread here holds the map, so a dead writer's pid was reused. A lock path
 * repairs both. */
ShmStatus shm_writer_state(const ShmMapping *map, ShmWriterState *out);
/* Only that repair: no key operation, no deadline. *repaired is 1 if this call
 * released a dead writer's lock. SHM_READONLY on a read-only or observing
 * mapping. */
ShmStatus shm_recover_writer(ShmCtx *ctx, ShmMapping *map, int *repaired);

#ifdef __cplusplus
}
#endif

#endif
