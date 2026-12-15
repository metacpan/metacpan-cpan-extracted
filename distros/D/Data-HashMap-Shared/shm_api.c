#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include "shm_api.h"

/* The common template only uses SV as an opaque cursor owner. */
typedef struct sv SV;
/* The template also carries the Perl-only operations. */
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-function"
#include "shm_ii.h"
#include "shm_is.h"
#include "shm_si.h"
#include "shm_ss.h"
#pragma GCC diagnostic pop

SHM_STATIC_ASSERT(SHM_VERSION == SHM_API_LAYOUT_VERSION, "foreign layout version");
SHM_STATIC_ASSERT(sizeof(void *) == 8, "foreign API requires a 64-bit process");

typedef struct ShmAttached {
    ShmMapping *map;
    struct ShmAttached *next;
} ShmAttached;

static pthread_mutex_t shm_attach_mu = PTHREAD_MUTEX_INITIALIZER;
static ShmAttached *shm_attached;

struct ShmTable {
    ShmVariant variant;
    uint32_t count;
    uint8_t routing;
    ShmMapping *maps[];
};

struct ShmCtx {
    ShmHandle *bindings;
    size_t count;
    size_t cap;
    uint64_t creation_timeout_ns;
    uint64_t timeout_ns;
    uint32_t fork_gen;
    uint64_t token;
    char *copy_buf;
    uint32_t copy_buf_size;
};

static uint32_t current_fork_gen(void) {
    return __atomic_load_n(&shm_fork_gen, __ATOMIC_RELAXED);
}

uint32_t shm_api_version(void) {
    return SHM_API_VERSION;
}

static uint32_t node_size(ShmVariant variant) {
    switch (variant) {
    case SHM_II: return sizeof(ShmNodeII);
    case SHM_IS: return sizeof(ShmNodeIS);
    case SHM_SI: return sizeof(ShmNodeSI);
    case SHM_SS: return sizeof(ShmNodeSS);
    }
    return 0;
}

static void (*resume_resize(ShmVariant variant))(ShmHandle *) {
    switch (variant) {
    case SHM_II: return shm_ii_rz_run;
    case SHM_IS: return shm_is_rz_run;
    case SHM_SI: return shm_si_rz_run;
    case SHM_SS: return shm_ss_rz_run;
    }
    return NULL;
}

static ShmStatus file_error(int error) {
    switch (error) {
    case ENOENT:
    case ENOTDIR: return SHM_MISS;
    case EAGAIN:
    case EINTR: return SHM_AGAIN;
    case ENOMEM: return SHM_NOMEM;
    case ELOOP:
    case ENAMETOOLONG: return SHM_INVALID;
    default: return SHM_IO;
    }
}

static int zero_header(const ShmHeader *hdr) {
    const unsigned char *p = (const unsigned char *)hdr;
    for (size_t i = 0; i < sizeof(*hdr); i++) if (p[i]) return 0;
    return 1;
}

static ShmStatus check_layout(ShmLayout *layout, const ShmHeader *hdr, uint64_t size,
                              ShmVariant variant, uint32_t width) {
    /* Under LOCK_SH no create is in progress: Perl initializes only an all-zero file. */
    if (!hdr->magic) return zero_header(hdr) ? SHM_AGAIN : SHM_CORRUPT;
    if (hdr->magic != SHM_MAGIC) return SHM_CORRUPT;
    if (hdr->version != SHM_API_LAYOUT_VERSION || hdr->variant_id != (uint32_t)variant ||
        hdr->node_size != width || hdr->routing > SHM_ROUTING_SPLIT) return SHM_INCOMPATIBLE;
    uint32_t cap = hdr->max_table_cap;
    if (cap < SHM_INITIAL_CAP || (cap & (cap - 1)) || hdr->shard_log2 > 13)
        return SHM_CORRUPT;
    shm_compute_layout(layout, cap, width, hdr->max_size != 0, hdr->default_ttl != 0,
                       variant != SHM_II, 0, hdr->arena_cap);
    if (hdr->total_size != size || layout->total_size != size ||
        hdr->nodes_off != layout->nodes_off || hdr->states_off != layout->states_off ||
        hdr->arena_off != layout->arena_off || hdr->arena_cap != layout->arena_cap ||
        hdr->reader_slots_off != layout->reader_slots_off) return SHM_CORRUPT;
    return SHM_OK;
}

enum { SHM_MODE_WRITE, SHM_MODE_FROZEN, SHM_MODE_OBSERVE };

static int mapping_mode(const ShmMapping *m) {
    return m->observe ? SHM_MODE_OBSERVE : m->readonly ? SHM_MODE_FROZEN : SHM_MODE_WRITE;
}

static ShmStatus check_attach_mode(const ShmHeader *hdr, int mode) {
    if (mode == SHM_MODE_OBSERVE) return SHM_OK;
    int sealed = __atomic_load_n(&hdr->sealed, __ATOMIC_ACQUIRE) != 0;
    if (sealed == (mode == SHM_MODE_FROZEN)) return SHM_OK;
    return sealed ? SHM_READONLY : SHM_INCOMPATIBLE;
}

static ShmStatus check_frozen_write(const ShmHeader *hdr, uint64_t id) {
    uint32_t seq = __atomic_load_n(&hdr->seq, __ATOMIC_ACQUIRE);
    uint32_t wlock = __atomic_load_n(&hdr->wlock, __ATOMIC_ACQUIRE);
    if (!(seq & 1) && !wlock) return SHM_OK;
    uint32_t holder = wlock & SHM_RWLOCK_PID_MASK;
    if (holder && shm_pid_alive(holder) &&
        (holder != (uint32_t)getpid() || shm_wrlock_held_by_id(id)))
        return SHM_AGAIN;
    if (__atomic_load_n(&hdr->seq, __ATOMIC_ACQUIRE) != seq ||
        __atomic_load_n(&hdr->wlock, __ATOMIC_ACQUIRE) != wlock) return SHM_AGAIN;
    return SHM_CORRUPT;
}

/* Caller holds shm_attach_mu. A miss leaves *out NULL. */
static ShmStatus find_attachment(const struct stat *st, ShmVariant variant, int mode,
                                 ShmMapping **out) {
    for (ShmAttached *entry = shm_attached; entry; entry = entry->next) {
        ShmMapping *m = entry->map;
        if (m->file_dev != st->st_dev || m->file_ino != st->st_ino) continue;
        if (m->hdr->variant_id != (uint32_t)variant ||
            m->mmap_size != (size_t)st->st_size) return SHM_INCOMPATIBLE;
        ShmStatus status = check_attach_mode(m->hdr, mode);
        if (status != SHM_OK) return status;
        if (mapping_mode(m) != mode) continue;  /* A sealed inode can still have an older RW view. */
        shm_mapping_ref(m);
        *out = m;
        return SHM_OK;
    }
    return SHM_OK;
}

static ShmStatus attach_fd(int fd, const struct stat *st, ShmVariant variant,
                           uint32_t width, int mode, ShmMapping **out) {
    ShmHeader snapshot;
    ssize_t n;
    do n = pread(fd, &snapshot, sizeof(snapshot), 0); while (n < 0 && errno == EINTR);
    if (n < 0) return file_error(errno);
    if (n != sizeof(snapshot)) return SHM_CORRUPT;

    ShmLayout layout;
    ShmStatus status = check_layout(&layout, &snapshot, (uint64_t)st->st_size, variant, width);
    if (status != SHM_OK) return status;

    pthread_mutex_lock(&shm_attach_mu);
    status = find_attachment(st, variant, mode, out);
    pthread_mutex_unlock(&shm_attach_mu);
    if (status != SHM_OK || *out) return status;

    size_t size = (size_t)st->st_size;
    ShmHeader *hdr = (ShmHeader *)mmap(NULL, size, PROT_READ | (mode == SHM_MODE_WRITE ? PROT_WRITE : 0),
                                      MAP_SHARED, fd, 0);
    if (hdr == MAP_FAILED) return file_error(errno);
    ShmLayout mapped_layout;
    status = check_layout(&mapped_layout, hdr, size, variant, width);
    uint64_t id = shm_map_id_of(st->st_dev, st->st_ino, hdr);
    if (status == SHM_OK && !shm_validate_header_live(hdr, variant, width, id))
        status = SHM_CORRUPT;
    if (status == SHM_OK) status = check_attach_mode(hdr, mode);
    if (status != SHM_OK) {
        munmap(hdr, size);
        return status;
    }
    ShmMapping *m = shm_alloc_mapping(hdr, size, variant != SHM_II, hdr->max_size != 0,
                                      hdr->default_ttl != 0, &mapped_layout, -1,
                                      st->st_dev, st->st_ino);
    if (!m) return SHM_NOMEM;
    ShmAttached *entry = (ShmAttached *)malloc(sizeof(*entry));
    if (!entry) {
        shm_mapping_unref(m);
        return SHM_NOMEM;
    }
    m->rz_resume = resume_resize(variant);
    m->fork_gen = current_fork_gen();
    m->readonly = mode != SHM_MODE_WRITE;
    m->observe = mode == SHM_MODE_OBSERVE;
    m->routing = hdr->routing;
    entry->map = m;

    /* Other attaches can finish while the live header is being validated. */
    pthread_mutex_lock(&shm_attach_mu);
    status = find_attachment(st, variant, mode, out);
    if (status == SHM_OK && !*out) {
        status = check_attach_mode(hdr, mode);
        if (status == SHM_OK) {
            entry->next = shm_attached;
            shm_attached = entry;
            *out = m;
        }
    }
    pthread_mutex_unlock(&shm_attach_mu);
    if (*out != m) {
        free(entry);
        shm_mapping_unref(m);
    }
    return status;
}

ShmStatus shm_attach(const char *path, ShmVariant variant, const ShmAttachOptions *options,
                     ShmMapping **out) {
    if (!out) return SHM_INVALID;
    *out = NULL;
    uint32_t width = node_size(variant);
    uint32_t flags = options ? options->flags : 0;
    if (!path || !*path || !width || (flags & ~(SHM_ATTACH_READONLY | SHM_ATTACH_OBSERVE | SHM_ATTACH_EXPECT_INODE)) ||
        (flags & SHM_ATTACH_READONLY && flags & SHM_ATTACH_OBSERVE))
        return SHM_INVALID;
    int mode = flags & SHM_ATTACH_OBSERVE ? SHM_MODE_OBSERVE
             : flags & SHM_ATTACH_READONLY ? SHM_MODE_FROZEN : SHM_MODE_WRITE;
    shm_atfork_ensure();
    if (current_fork_gen() != 1) return SHM_INCOMPATIBLE;  /* exec before attaching */
    int fd = open(path, (mode == SHM_MODE_WRITE ? O_RDWR : O_RDONLY) | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return file_error(errno);
    struct stat st, named;
    ShmStatus status;
    if (fstat(fd, &st) < 0) status = file_error(errno);
    else if (!S_ISREG(st.st_mode)) status = SHM_INVALID;
    else if (flock(fd, LOCK_SH | LOCK_NB) < 0) status = file_error(errno);
    else {
        if (fstat(fd, &st) < 0 || lstat(path, &named) < 0) status = file_error(errno);
        else if (st.st_dev != named.st_dev || st.st_ino != named.st_ino) status = SHM_AGAIN;
        else if ((flags & SHM_ATTACH_EXPECT_INODE) &&
                 ((uint64_t)st.st_dev != options->expected_dev || (uint64_t)st.st_ino != options->expected_ino))
            status = SHM_INCOMPATIBLE;
        else if (st.st_size == 0) status = SHM_AGAIN;  /* a Perl create in progress */
        else if (st.st_size < (off_t)sizeof(ShmHeader)) status = SHM_CORRUPT;
        else {
            status = attach_fd(fd, &st, variant, width, mode, out);
            if (status == SHM_OK && mode == SHM_MODE_FROZEN) {
                status = check_frozen_write((*out)->hdr, (*out)->map_id);
                if (status != SHM_OK) {
                    shm_detach(*out);
                    *out = NULL;
                }
            }
        }
        /* The mapping keeps the file description alive after close(fd). */
        int rc;
        do rc = flock(fd, LOCK_UN); while (rc < 0 && errno == EINTR);
        if (rc < 0 && status == SHM_OK) {
            status = file_error(errno);
            shm_detach(*out);
            *out = NULL;
        }
    }
    close(fd);
    return status;
}

static int drop_shared_ref(ShmMapping *map) {
    uint32_t refs = __atomic_load_n(&map->refs, __ATOMIC_RELAXED);
    while (refs > 1) {
        if (__atomic_compare_exchange_n(&map->refs, &refs, refs - 1, 1,
                                        __ATOMIC_RELEASE, __ATOMIC_RELAXED))
            return 1;
    }
    return 0;
}

void shm_detach(ShmMapping *map) {
    if (!map || current_fork_gen() != map->fork_gen || drop_shared_ref(map)) return;
    pthread_mutex_lock(&shm_attach_mu);
    /* An attach can take a reference before we acquire the registry mutex. */
    if (!drop_shared_ref(map)) {
        ShmAttached **entry = &shm_attached;
        while (*entry && (*entry)->map != map) entry = &(*entry)->next;
        if (*entry) {
            ShmAttached *removed = *entry;
            *entry = removed->next;
            free(removed);
        }
        shm_mapping_unref(map);
    }
    pthread_mutex_unlock(&shm_attach_mu);
}

static ShmStatus attach_shard(const char *prefix, uint32_t idx, ShmVariant variant,
                             const ShmAttachOptions *options, ShmMapping **out) {
    char path[PATH_MAX];
    int n = snprintf(path, sizeof(path), "%s.%u", prefix, idx);
    if (n < 0 || (size_t)n >= sizeof(path)) return SHM_INVALID;
    return shm_attach(path, variant, options, out);
}

static int matching_shard(const ShmMapping *first, const ShmMapping *later) {
    const ShmHeader *a = first->hdr, *b = later->hdr;
    return first->routing == later->routing && a->max_table_cap == b->max_table_cap &&
           a->max_size == b->max_size && a->default_ttl == b->default_ttl &&
           a->lru_skip == b->lru_skip && a->arena_cap == b->arena_cap;
}

ShmStatus shm_attach_sharded(const char *prefix, ShmVariant variant,
                             const ShmAttachOptions *options, ShmTable **out) {
    if (!out) return SHM_INVALID;
    *out = NULL;
    if (!prefix || !*prefix || (options && (options->flags & SHM_ATTACH_EXPECT_INODE)))
        return SHM_INVALID;
    ShmMapping *first;
    ShmStatus status = attach_shard(prefix, 0, variant, options, &first);
    if (status != SHM_OK) return status;
    uint32_t count = options ? options->legacy_shards : 0;
    uint8_t stamp = __atomic_load_n(&first->hdr->shard_log2, __ATOMIC_ACQUIRE);
    if (stamp > 13) {
        shm_detach(first);
        return SHM_CORRUPT;
    }
    if (first->routing == SHM_ROUTING_SPLIT || stamp) {
        if (!stamp) {
            shm_detach(first);
            return SHM_AGAIN;  /* creator has not stamped the set */
        }
        count = 1u << (stamp - 1);
    }
    if (!count || count > SHM_MAX_SHARDS || (count & (count - 1))) {
        shm_detach(first);
        return SHM_INCOMPATIBLE;
    }
    ShmTable *table = (ShmTable *)calloc(1, sizeof(*table) + count * sizeof(table->maps[0]));
    if (!table) {
        shm_detach(first);
        return SHM_NOMEM;
    }
    table->variant = variant;
    table->count = count;
    table->routing = first->routing;
    table->maps[0] = first;
    for (uint32_t i = 1; i < count; i++) {
        status = attach_shard(prefix, i, variant, options, &table->maps[i]);
        if (status != SHM_OK) break;
        ShmMapping *m = table->maps[i];
        uint8_t later_stamp = __atomic_load_n(&m->hdr->shard_log2, __ATOMIC_ACQUIRE);
        if (!matching_shard(first, m) || stamp != later_stamp) {
            status = !later_stamp && stamp && matching_shard(first, m) ? SHM_AGAIN : SHM_INCOMPATIBLE;
            break;
        }
        for (uint32_t j = 0; j < i; j++) {
            if (table->maps[j] == m) {
                status = SHM_INCOMPATIBLE;
                break;
            }
        }
        if (status != SHM_OK) break;
    }
    if (status != SHM_OK) {
        shm_table_free(table);
        return status;
    }
    *out = table;
    return SHM_OK;
}

void shm_table_free(ShmTable *table) {
    if (!table) return;
    for (uint32_t i = 0; i < table->count; i++) shm_detach(table->maps[i]);
    free(table);
}

uint32_t shm_table_shards(const ShmTable *table) {
    return table ? table->count : 0;
}

static ShmStatus check_bytes(ShmValue value) {
    if (value.size > SHM_MAX_STR_LEN) return SHM_TOO_LARGE;
    if ((value.size && !value.bytes) || value.utf8 > 1) return SHM_INVALID;
    return SHM_OK;
}

static const char *value_bytes(ShmValue value) {
    return value.bytes ? (const char *)value.bytes : "";
}

ShmStatus shm_route_index(const ShmTable *table, ShmValue key, uint32_t *idx) {
    if (!table || !idx) return SHM_INVALID;
    uint64_t hash;
    if (table->variant == SHM_SI || table->variant == SHM_SS) {
        ShmStatus status = check_bytes(key);
        if (status != SHM_OK) return status;
        hash = shm_hash_string(value_bytes(key), (uint32_t)key.size);
    } else {
        hash = shm_hash_int64(key.integer);
    }
    *idx = shm_hash_to_shard(hash, table->count - 1, table->routing == SHM_ROUTING_SPLIT);
    return SHM_OK;
}

ShmStatus shm_table_shard(const ShmTable *table, uint32_t idx, ShmMapping **out) {
    if (!out) return SHM_INVALID;
    *out = NULL;
    if (!table || idx >= table->count) return SHM_INVALID;
    ShmMapping *map = table->maps[idx];
    if (map->fork_gen != current_fork_gen()) return SHM_INCOMPATIBLE;
    *out = map;
    return SHM_OK;
}

static ShmStatus route_mapping(const ShmTable *table, ShmValue key, ShmMapping **out) {
    if (!out) return SHM_INVALID;
    *out = NULL;
    uint32_t idx;
    ShmStatus status = shm_route_index(table, key, &idx);
    return status == SHM_OK ? shm_table_shard(table, idx, out) : status;
}

ShmStatus shm_route(const ShmTable *table, ShmValue key, ShmMapping **out) {
    ShmStatus status = route_mapping(table, key, out);
    if (status == SHM_OK) shm_mapping_ref(*out);
    return status;
}

ShmStatus shm_route_borrowed(const ShmTable *table, ShmValue key, ShmMapping **out) {
    return route_mapping(table, key, out);
}

ShmCtx *shm_ctx_new(uint32_t timeout_ms) {
    ShmCtx *ctx = (ShmCtx *)calloc(1, sizeof(*ctx));
    if (!ctx) return NULL;
    ctx->creation_timeout_ns = (uint64_t)(timeout_ms ? timeout_ms : SHM_API_DEFAULT_TIMEOUT_MS) * 1000000;
    ctx->timeout_ns = ctx->creation_timeout_ns;
    ctx->fork_gen = current_fork_gen();
    ctx->token = shm_token_new();
    return ctx;
}

ShmStatus shm_ctx_set_timeout_ns(ShmCtx *ctx, int64_t timeout_ns) {
    if (!ctx || timeout_ns < 0) return SHM_INVALID;
    ctx->timeout_ns = timeout_ns ? (uint64_t)timeout_ns : ctx->creation_timeout_ns;
    return SHM_OK;
}

ShmStatus shm_ctx_release_all(ShmCtx *ctx) {
    if (!ctx) return SHM_INVALID;
    if (ctx->fork_gen != current_fork_gen()) return SHM_INCOMPATIBLE;
    for (size_t i = 0; i < ctx->count; i++) {
        ShmHandle *h = &ctx->bindings[i];
        if (h->ctx.lock_depth || shm_wrlock_owned(h)) return SHM_AGAIN;
    }
    for (size_t i = 0; i < ctx->count; i++) {
        ShmHandle *h = &ctx->bindings[i];
        shm_release_reader(h);
        shm_detach(h->mapping);
    }
    ctx->count = 0;
    return SHM_OK;
}

size_t shm_ctx_slots_in_use(const ShmCtx *ctx) {
    size_t count = 0;
    uint32_t gen = current_fork_gen();
    if (!ctx || ctx->fork_gen != gen) return 0;
    for (size_t i = 0; i < ctx->count; i++) {
        const ShmMapCtx *local = &ctx->bindings[i].ctx;
        if (local->cached_fork_gen == gen && local->my_slot_idx != UINT32_MAX) count++;
    }
    return count;
}

uint64_t shm_writer_registry_overflows(void) {
    return __atomic_load_n(&shm_wrlock_overflows, __ATOMIC_RELAXED);
}

void shm_ctx_free(ShmCtx *ctx) {
    if (shm_ctx_release_all(ctx) != SHM_OK) return;
    free(ctx->bindings);
    free(ctx->copy_buf);
    free(ctx);
}

static ShmHandle *binding(ShmCtx *ctx, ShmMapping *map) {
    size_t low = 0, high = ctx->count;
    uintptr_t addr = (uintptr_t)map;
    while (low < high) {
        size_t mid = low + (high - low) / 2;
        if ((uintptr_t)ctx->bindings[mid].mapping < addr) low = mid + 1;
        else high = mid;
    }
    if (low < ctx->count && ctx->bindings[low].mapping == map)
        return &ctx->bindings[low];
    if (ctx->count == ctx->cap) {
        if (ctx->cap > SIZE_MAX / sizeof(*ctx->bindings) / 2) return NULL;
        size_t cap = ctx->cap ? ctx->cap * 2 : 8;
        ShmHandle *new_bindings = (ShmHandle *)realloc(ctx->bindings, cap * sizeof(*new_bindings));
        if (!new_bindings) return NULL;
        ctx->bindings = new_bindings;
        ctx->cap = cap;
    }
    ShmHandle *h = &ctx->bindings[low];
    memmove(h + 1, h, (ctx->count - low) * sizeof(*h));
    memset(h, 0, sizeof(*h));
    ctx->count++;
    shm_mapping_ref(map);
    shm_init_handle(h, map, ctx->token);
    h->ctx.readonly = map->readonly;
    return h;
}

typedef enum { SHM_OP_READ, SHM_OP_WRITE, SHM_OP_WRITE_TTL, SHM_OP_WRITE_INT } ShmOp;

/* timeout_ns is positive: even at clock origin a bounded deadline is nonzero. */
static uint64_t deadline_after(uint64_t now, uint64_t timeout_ns) {
    return timeout_ns > UINT64_MAX - now ? UINT64_MAX : now + timeout_ns;
}

static ShmStatus start_op(ShmCtx *ctx, ShmMapping *map, ShmValue key, ShmOp op,
                           const ShmValue *value, ShmHandle **out) {
    if (!ctx || !map) return SHM_INVALID;
    uint32_t gen = current_fork_gen();
    if (ctx->fork_gen != gen || map->fork_gen != gen) return SHM_INCOMPATIBLE;
    int sealed = map->readonly || __atomic_load_n(&map->hdr->sealed, __ATOMIC_ACQUIRE);
    if (op != SHM_OP_READ && sealed)
        return SHM_READONLY;
    uint32_t variant = map->hdr->variant_id;
    if (variant == SHM_SI || variant == SHM_SS) {
        ShmStatus status = check_bytes(key);
        if (status != SHM_OK) return status;
    }
    if (op == SHM_OP_WRITE_INT && variant != SHM_II && variant != SHM_SI)
        return SHM_INCOMPATIBLE;
    if (op == SHM_OP_WRITE_TTL && !map->expires_at) return SHM_INCOMPATIBLE;
    if (value && (variant == SHM_IS || variant == SHM_SS)) {
        ShmStatus status = check_bytes(*value);
        if (status != SHM_OK) return status;
    }
    ShmHandle *h = binding(ctx, map);
    if (!h) return SHM_NOMEM;
    if (shm_wrlock_owned(h)) return SHM_AGAIN;
    h->ctx.readonly = sealed;
    h->ctx.error = 0;
    h->ctx.deadline_ns = deadline_after(shm_monotonic_ns(), ctx->timeout_ns);
    *out = h;
    return SHM_OK;
}

static ShmStatus result(const ShmHandle *h, int ok, ShmStatus negative) {
    switch (h->ctx.error) {
    case ETIMEDOUT: return SHM_TIMEOUT;
    case ENOBUFS: return SHM_TOO_LARGE;
    case EILSEQ: return SHM_CORRUPT;
    case ENOMEM: return SHM_NOMEM;
    case EAGAIN: return SHM_AGAIN;
    case EROFS: return SHM_READONLY;
    case ESTALE: return SHM_STALE;
    default: return ok ? SHM_OK : negative;
    }
}

ShmStatus shm_get_copy(ShmCtx *ctx, ShmMapping *map, ShmValue key, void *out,
                       size_t out_cap, size_t *out_len, uint32_t *out_utf8) {
    if (out_len) *out_len = 0;
    if (out_utf8) *out_utf8 = 0;
    if (out_cap && !out) return SHM_INVALID;
    ShmHandle *h;
    ShmStatus status = start_op(ctx, map, key, SHM_OP_READ, NULL, &h);
    if (status != SHM_OK) return status;
    int ok;
    uint32_t len = 0;
    bool utf8 = false;
    const char *bytes = NULL;
    int64_t integer;
    h->ctx.copy_limit = out_cap;
    h->ctx.copy_buf = ctx->copy_buf;
    h->ctx.copy_buf_size = ctx->copy_buf_size;
    switch (map->hdr->variant_id) {
    case SHM_II: ok = shm_ii_get(h, key.integer, &integer); break;
    case SHM_IS: ok = shm_is_get(h, key.integer, &bytes, &len, &utf8); break;
    case SHM_SI: ok = shm_si_get(h, value_bytes(key), key.size, key.utf8, &integer); break;
    case SHM_SS: ok = shm_ss_get(h, value_bytes(key), key.size, key.utf8, &bytes, &len, &utf8); break;
    default: ok = 0; break;
    }
    ctx->copy_buf = h->ctx.copy_buf;
    ctx->copy_buf_size = h->ctx.copy_buf_size;
    h->ctx.copy_buf = NULL;
    h->ctx.copy_buf_size = 0;
    status = result(h, ok, SHM_MISS);
    if (status == SHM_OK && !bytes) {
        bytes = (const char *)&integer;
        len = sizeof(integer);
    }
    if (status == SHM_OK || status == SHM_TOO_LARGE) {
        if (out_len) *out_len = len;
        if (status == SHM_TOO_LARGE || len > out_cap) return SHM_TOO_LARGE;
        if (len) memcpy(out, bytes, len);
        if (out_utf8) *out_utf8 = utf8;
    }
    return status;
}

ShmStatus shm_exists(ShmCtx *ctx, ShmMapping *map, ShmValue key) {
    ShmHandle *h;
    ShmStatus status = start_op(ctx, map, key, SHM_OP_READ, NULL, &h);
    if (status != SHM_OK) return status;
    int ok;
    switch (map->hdr->variant_id) {
    case SHM_II: ok = shm_ii_exists(h, key.integer); break;
    case SHM_IS: ok = shm_is_exists(h, key.integer); break;
    case SHM_SI: ok = shm_si_exists(h, value_bytes(key), key.size, key.utf8); break;
    case SHM_SS: ok = shm_ss_exists(h, value_bytes(key), key.size, key.utf8); break;
    default: return SHM_INCOMPATIBLE;
    }
    return result(h, ok, SHM_MISS);
}

ShmStatus shm_put_ttl(ShmCtx *ctx, ShmMapping *map, ShmValue key, ShmValue value, uint32_t ttl) {
    ShmHandle *h;
    ShmOp op = ttl && ttl != SHM_API_DEFAULT_TTL ? SHM_OP_WRITE_TTL : SHM_OP_WRITE;
    ShmStatus status = start_op(ctx, map, key, op, &value, &h);
    if (status != SHM_OK) return status;
    if (ttl == SHM_TTL_USE_DEFAULT - 1) ttl = SHM_TTL_USE_DEFAULT - 2;
    int ok;
    switch (map->hdr->variant_id) {
    case SHM_II: ok = shm_ii_put_impl(h, key.integer, value.integer, ttl); break;
    case SHM_IS: ok = shm_is_put_impl(h, key.integer, value_bytes(value), value.size, value.utf8, ttl); break;
    case SHM_SI: ok = shm_si_put_impl(h, value_bytes(key), key.size, key.utf8, value.integer, ttl); break;
    case SHM_SS: ok = shm_ss_put_impl(h, value_bytes(key), key.size, key.utf8,
                                     value_bytes(value), value.size, value.utf8, ttl); break;
    default: return SHM_INCOMPATIBLE;
    }
    return result(h, ok, SHM_TOO_LARGE);
}

ShmStatus shm_add_ttl(ShmCtx *ctx, ShmMapping *map, ShmValue key, ShmValue value, uint32_t ttl) {
    ShmHandle *h;
    ShmOp op = ttl && ttl != SHM_API_DEFAULT_TTL ? SHM_OP_WRITE_TTL : SHM_OP_WRITE;
    ShmStatus status = start_op(ctx, map, key, op, &value, &h);
    if (status != SHM_OK) return status;
    if (ttl == SHM_TTL_USE_DEFAULT - 1) ttl = SHM_TTL_USE_DEFAULT - 2;
    int ok;
    switch (map->hdr->variant_id) {
    case SHM_II: ok = shm_ii_add_impl(h, key.integer, value.integer, ttl); break;
    case SHM_IS: ok = shm_is_add_impl(h, key.integer, value_bytes(value), value.size, value.utf8, ttl); break;
    case SHM_SI: ok = shm_si_add_impl(h, value_bytes(key), key.size, key.utf8, value.integer, ttl); break;
    case SHM_SS: ok = shm_ss_add_impl(h, value_bytes(key), key.size, key.utf8,
                                     value_bytes(value), value.size, value.utf8, ttl); break;
    default: return SHM_INCOMPATIBLE;
    }
    return result(h, ok, SHM_EXISTS);
}

ShmStatus shm_incr_by(ShmCtx *ctx, ShmMapping *map, ShmValue key, int64_t delta, int64_t *out) {
    if (!out) return SHM_INVALID;
    ShmHandle *h;
    ShmStatus status = start_op(ctx, map, key, SHM_OP_WRITE_INT, NULL, &h);
    if (status != SHM_OK) return status;
    int ok = 0;
    int64_t value;
    switch (map->hdr->variant_id) {
    case SHM_II: value = shm_ii_incr_by(h, key.integer, delta, &ok); break;
    case SHM_SI: value = shm_si_incr_by(h, value_bytes(key), key.size, key.utf8, delta, &ok); break;
    default: return SHM_INCOMPATIBLE;
    }
    status = result(h, ok, SHM_TOO_LARGE);
    if (status == SHM_OK) *out = value;
    return status;
}

ShmStatus shm_cas_i64(ShmCtx *ctx, ShmMapping *map, ShmValue key, int64_t expected, int64_t desired) {
    ShmHandle *h;
    ShmStatus status = start_op(ctx, map, key, SHM_OP_WRITE_INT, NULL, &h);
    if (status != SHM_OK) return status;
    int ok;
    switch (map->hdr->variant_id) {
    case SHM_II: ok = shm_ii_cas(h, key.integer, expected, desired); break;
    case SHM_SI: ok = shm_si_cas(h, value_bytes(key), key.size, key.utf8, expected, desired); break;
    default: return SHM_INCOMPATIBLE;
    }
    return result(h, ok, SHM_MISS);
}

ShmStatus shm_delete(ShmCtx *ctx, ShmMapping *map, ShmValue key) {
    ShmHandle *h;
    ShmStatus status = start_op(ctx, map, key, SHM_OP_WRITE, NULL, &h);
    if (status != SHM_OK) return status;
    int ok;
    switch (map->hdr->variant_id) {
    case SHM_II: ok = shm_ii_remove(h, key.integer); break;
    case SHM_IS: ok = shm_is_remove(h, key.integer); break;
    case SHM_SI: ok = shm_si_remove(h, value_bytes(key), key.size, key.utf8); break;
    case SHM_SS: ok = shm_ss_remove(h, value_bytes(key), key.size, key.utf8); break;
    default: return SHM_INCOMPATIBLE;
    }
    return result(h, ok, SHM_MISS);
}

ShmStatus shm_mapping_file(const ShmMapping *map, uint64_t *dev, uint64_t *ino) {
    if (!map || !dev || !ino) return SHM_INVALID;
    *dev = (uint64_t)map->file_dev;
    *ino = (uint64_t)map->file_ino;
    return SHM_OK;
}

static ShmWriterState writer_state(const ShmMapping *map, uint32_t word) {
    if (word < SHM_RWLOCK_WRITER_BIT) return SHM_WRITER_NONE;
    uint32_t pid = word & SHM_RWLOCK_PID_MASK;
    if (pid != (uint32_t)getpid()) return shm_pid_alive(pid) ? SHM_WRITER_LIVE : SHM_WRITER_DEAD;
    uint64_t holds = __atomic_load_n(&map->writers->holds, __ATOMIC_SEQ_CST);
    if ((uint32_t)holds != 0) return SHM_WRITER_LIVE;
    /* A hold that wrote the word may have ended before holds was read: its
     * unlock clears the word first, and a new hold moves the generation. */
    if (__atomic_load_n(&map->hdr->wlock, __ATOMIC_SEQ_CST) != word ||
        __atomic_load_n(&map->writers->holds, __ATOMIC_SEQ_CST) != holds)
        return SHM_WRITER_LIVE;
    return SHM_WRITER_RECYCLED;
}

ShmStatus shm_writer_state(const ShmMapping *map, ShmWriterState *out) {
    if (!map || !out) return SHM_INVALID;
    if (map->fork_gen != current_fork_gen()) return SHM_INCOMPATIBLE;
    *out = writer_state(map, __atomic_load_n(&map->hdr->wlock, __ATOMIC_SEQ_CST));
    return SHM_OK;
}

ShmStatus shm_recover_writer(ShmCtx *ctx, ShmMapping *map, int *repaired) {
    if (!ctx || !map || !repaired) return SHM_INVALID;
    *repaired = 0;
    uint32_t gen = current_fork_gen();
    if (ctx->fork_gen != gen || map->fork_gen != gen) return SHM_INCOMPATIBLE;
    if (map->readonly) return SHM_READONLY;
    uint32_t word = __atomic_load_n(&map->hdr->wlock, __ATOMIC_SEQ_CST);
    if (writer_state(map, word) < SHM_WRITER_DEAD) return SHM_OK;
    ShmHandle *h = binding(ctx, map);
    if (!h) return SHM_NOMEM;
    h->ctx.error = 0;
    h->ctx.deadline_ns = 0;
    shm_prepare_reader_slot(h);
    *repaired = shm_recover_stale_lock(h, word);
    return SHM_OK;
}
