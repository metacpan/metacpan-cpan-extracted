#ifndef TRIPLEBUFFER_H
#define TRIPLEBUFFER_H

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <linux/futex.h>
#include <sys/eventfd.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/syscall.h>

#if defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__
#error "triplebuffer.h: requires little-endian architecture"
#endif

#define TB_MAGIC        0x46425554U
#define TB_VERSION      1
#define TB_STRUCT_VERSION 2
#define TB_MAX_DIMS     8
#define TB_MAX_FIELDS   4096
#define TB_MAX_NAME     255
#define TB_MAX_SLOTS    64
#define TB_READER_SLOTS 1024
#define TB_MAX_BYTES    (UINT64_C(1) << 40)
#define TB_PID_BITS     23
#define TB_PID_MASK     ((UINT64_C(1) << TB_PID_BITS) - 1)
#define TB_ERR_BUFLEN   (PATH_MAX + 256)
#define TB_ERR(...)     snprintf(errbuf, TB_ERR_BUFLEN, __VA_ARGS__)

_Static_assert(__atomic_always_lock_free(8, 0), "requires lock-free 64-bit atomics");

enum TbDtype {
    TB_F64, TB_F32, TB_I64, TB_I32, TB_I16,
    TB_I8, TB_U64, TB_U32, TB_U16, TB_U8, TB_NTYPES
};

static const uint32_t tb_itemsize_tab[TB_NTYPES] = { 8, 4, 8, 4, 2, 1, 8, 4, 2, 1 };
static const char *const tb_name_tab[TB_NTYPES] =
    { "f64", "f32", "i64", "i32", "i16", "i8", "u64", "u32", "u16", "u8" };

typedef struct {
    uint32_t dtype, ndim, slots, keep;
    uint64_t shape[TB_MAX_DIMS];
} TbLayout;

typedef struct {
    uint32_t magic, version;
    TbLayout layout;
    uint64_t total_size;
    uint64_t seq, writer, owner_epoch;
    uint64_t claims_failed, recoveries;
    uint32_t pub_wake, slot_wake;
    uint64_t frame_bytes;
    uint32_t nfields;
    uint8_t reserved[100];
} TbHeader;

typedef struct {
    uint64_t shape[TB_MAX_DIMS];
    uint64_t offset, bytes;
    char name[TB_MAX_NAME + 1];
    uint16_t name_len;
    uint8_t dtype, ndim;
    uint32_t reserved;
} TbField;

typedef struct {
    uint64_t seq;
    double timestamp;
} TbFrame;

typedef struct {
    uint64_t owner;
    uint64_t mask;
} TbReader;

typedef struct {
    TbHeader hdr;
    TbFrame frames[TB_MAX_SLOTS];
    TbReader readers[TB_READER_SLOTS];
} TbShared;

typedef struct {
    TbLayout layout;
    size_t frame_bytes, stride, data_off, total_size;
    uint32_t nfields;
    TbField *fields;
} TbGeometry;

typedef struct {
    TbShared *shared;
    TbGeometry geo;
    char *data;
    char *path;
    int backing_fd, notify_fd, auto_notify;
    uint32_t fork_gen, pid;
    int claimed, reader;
    uint64_t held;
    uint32_t depth[TB_MAX_SLOTS];
} TbHandle;

typedef struct {
    int slot;
    uint64_t seq;
    double timestamp;
} TbAcquired;

_Static_assert(sizeof(TbHeader) == 256, "TbHeader layout changed");
_Static_assert(sizeof(TbFrame) == 16 && sizeof(TbReader) == 16, "TbShared layout changed");
_Static_assert(sizeof(TbField) == 344, "TbField layout changed");

static uint32_t tb_fork_gen = 1;
static pthread_once_t tb_atfork_once = PTHREAD_ONCE_INIT;
static int tb_atfork_result;

static void tb_on_fork_child(void) {
    __atomic_add_fetch(&tb_fork_gen, 1, __ATOMIC_RELAXED);
}

static void tb_atfork_init(void) {
    tb_atfork_result = pthread_atfork(NULL, NULL, tb_on_fork_child);
}

static void tb_refresh_pid(TbHandle *h) {
    uint32_t gen = __atomic_load_n(&tb_fork_gen, __ATOMIC_RELAXED);
    if (h->fork_gen == gen) return;
    h->fork_gen = gen;
    h->pid = (uint32_t)getpid();
    h->claimed = h->reader = -1;
    h->held = 0;
    memset(h->depth, 0, sizeof h->depth);
}

static int tb_dtype_from_name(const char *name, size_t len) {
    for (int i = 0; i < TB_NTYPES; i++)
        if (strlen(tb_name_tab[i]) == len && memcmp(tb_name_tab[i], name, len) == 0)
            return i;
    return -1;
}

static const TbField *tb_find_field(const TbGeometry *geo, uint32_t limit,
                                    const char *name, size_t len) {
    for (uint32_t i = 0; i < limit; i++) {
        const TbField *f = &geo->fields[i];
        if (f->name_len == len && !memcmp(f->name, name, len)) return f;
    }
    return NULL;
}

static size_t tb_align(size_t bytes, size_t align) {
    return (bytes + align - 1) & ~(align - 1);
}

static size_t tb_array_bytes(uint32_t dtype, uint32_t ndim, const uint64_t *shape) {
    uint64_t bytes = tb_itemsize_tab[dtype];
    for (uint32_t i = 0; i < ndim; i++) {
        if (!shape[i] || shape[i] > TB_MAX_BYTES / bytes) return 0;
        bytes *= shape[i];
    }
    return (size_t)bytes;
}

static size_t tb_struct_bytes(TbGeometry *geo, int validate, char *errbuf) {
    size_t end = 0;
    for (uint32_t i = 0; i < geo->nfields; i++) {
        TbField *f = &geo->fields[i];
        if (f->dtype >= TB_NTYPES || f->ndim > TB_MAX_DIMS ||
            !f->name_len || f->name_len > TB_MAX_NAME || memchr(f->name, 0, f->name_len)) {
            TB_ERR("invalid field descriptor");
            return 0;
        }
        if (tb_find_field(geo, i, f->name, f->name_len)) {
            TB_ERR("duplicate field '%.*s'", (int)f->name_len, f->name);
            return 0;
        }
        size_t offset = tb_align(end, 64);
        size_t bytes = tb_array_bytes(f->dtype, f->ndim, f->shape);
        if (!bytes || bytes > TB_MAX_BYTES - offset) {
            TB_ERR("invalid shape or frame size overflow for '%.*s'", (int)f->name_len, f->name);
            return 0;
        }
        if (validate && (f->offset != offset || f->bytes != bytes)) {
            TB_ERR("invalid field offset or size for '%.*s'", (int)f->name_len, f->name);
            return 0;
        }
        f->offset = offset;
        f->bytes = bytes;
        end = offset + bytes;
    }
    return end;
}

static int tb_geometry(TbGeometry *geo, int validate, char *errbuf) {
    const TbLayout *layout = &geo->layout;
    if (!geo->nfields &&
        (layout->dtype >= TB_NTYPES || !layout->ndim || layout->ndim > TB_MAX_DIMS)) {
        TB_ERR("invalid dtype or shape");
        return 0;
    }
    if (layout->slots < 3 || layout->slots > TB_MAX_SLOTS) {
        TB_ERR("slots must be between 3 and %d", TB_MAX_SLOTS);
        return 0;
    }
    if (!layout->keep || layout->keep > layout->slots - 2) {
        TB_ERR("keep must be between 1 and slots - 2");
        return 0;
    }
    size_t bytes;
    if (geo->nfields) {
        bytes = tb_struct_bytes(geo, validate, errbuf);
        if (!bytes) return 0;
    } else {
        bytes = tb_array_bytes(layout->dtype, layout->ndim, layout->shape);
        if (!bytes) {
            TB_ERR("invalid shape or frame size overflow");
            return 0;
        }
    }
    size_t align = 64;
    if (bytes >= 4096) {
        long page = sysconf(_SC_PAGESIZE);
        if (page < 64 || (uint64_t)page > TB_MAX_BYTES || (page & (page - 1))) {
            TB_ERR("invalid page size");
            return 0;
        }
        align = (size_t)page;
    }
    size_t stride = tb_align(bytes, align);
    size_t data_off = tb_align(sizeof(TbShared) + geo->nfields * sizeof(TbField), align);
    if (stride > (TB_MAX_BYTES - data_off) / layout->slots) {
        TB_ERR("buffer size overflow");
        return 0;
    }
    geo->frame_bytes = bytes;
    geo->stride = stride;
    geo->data_off = data_off;
    geo->total_size = data_off + stride * layout->slots;
    return 1;
}

static int tb_secure_open(const char *path, mode_t mode, int create, char *errbuf) {
    for (int attempt = 0; attempt < 100; attempt++) {
        if (create) {
            int fd = open(path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode);
            if (fd >= 0) return fd;
            if (errno != EEXIST) {
                TB_ERR("create %s: %s", path, strerror(errno));
                return -1;
            }
        }
        int fd = open(path, O_RDWR | O_NOFOLLOW | O_CLOEXEC);
        if (fd >= 0) return fd;
        if (create && errno == ENOENT) continue;
        TB_ERR("open %s: %s", path, strerror(errno));
        return -1;
    }
    TB_ERR("open %s: create/attach kept racing", path);
    return -1;
}

static int tb_reserve(int fd, size_t size) {
    sigset_t all, old;
    sigfillset(&all);
    int blocked = pthread_sigmask(SIG_BLOCK, &all, &old) == 0;
    int err;
    do err = posix_fallocate(fd, 0, (off_t)size); while (err == EINTR);
    if (blocked) pthread_sigmask(SIG_SETMASK, &old, NULL);
    if (err == 0 || err == EOPNOTSUPP || err == EINVAL) return 0;
    errno = err;
    return -1;
}

static int tb_size_file(int fd, size_t size, char *errbuf) {
    if (ftruncate(fd, (off_t)size) != 0) {
        TB_ERR("ftruncate: %s", strerror(errno));
        return 0;
    }
    if (tb_reserve(fd, size) != 0) {
        int err = errno;
        if (ftruncate(fd, 0) != 0)
            TB_ERR("cannot reserve %zu bytes or reset the file: %s", size, strerror(err));
        else
            TB_ERR("cannot reserve %zu bytes: %s", size, strerror(err));
        return 0;
    }
    return 1;
}

static void tb_init(TbShared *shared, const TbGeometry *geo) {
    memset(shared, 0, sizeof *shared);
    shared->hdr.version = geo->nfields ? TB_STRUCT_VERSION : TB_VERSION;
    shared->hdr.layout = geo->layout;
    shared->hdr.total_size = geo->total_size;
    if (geo->nfields) {
        shared->hdr.frame_bytes = geo->frame_bytes;
        shared->hdr.nfields = geo->nfields;
        memcpy(shared + 1, geo->fields, geo->nfields * sizeof(TbField));
    }
    __atomic_store_n(&shared->hdr.magic, TB_MAGIC, __ATOMIC_RELEASE);
}

static int tb_copy_fields(TbGeometry *geo, const void *fields, char *errbuf) {
    size_t bytes = geo->nfields * sizeof(TbField);
    geo->fields = malloc(bytes);
    if (!geo->fields) {
        TB_ERR("out of memory");
        return 0;
    }
    memcpy(geo->fields, fields, bytes);
    return 1;
}

static int tb_same_geometry(const TbGeometry *a, const TbGeometry *b) {
    if (a->nfields != b->nfields) return 0;
    if (!a->nfields) return !memcmp(&a->layout, &b->layout, sizeof a->layout);
    if (a->layout.slots != b->layout.slots || a->layout.keep != b->layout.keep) return 0;
    for (uint32_t i = 0; i < a->nfields; i++) {
        const TbField *x = &a->fields[i], *y = &b->fields[i];
        if (x->dtype != y->dtype || x->ndim != y->ndim || x->name_len != y->name_len ||
            memcmp(x->name, y->name, x->name_len) ||
            memcmp(x->shape, y->shape, x->ndim * sizeof(uint64_t))) return 0;
    }
    return 1;
}

static TbHandle *tb_setup(TbShared *shared, const TbGeometry *geo, const char *path,
                          int fd, int auto_notify, char *errbuf) {
    int err = pthread_once(&tb_atfork_once, tb_atfork_init);
    if (err || tb_atfork_result) {
        TB_ERR("pthread_atfork: %s", strerror(err ? err : tb_atfork_result));
        return NULL;
    }
    TbHandle *h = calloc(1, sizeof *h);
    if (!h) {
        TB_ERR("out of memory");
        return NULL;
    }
    if (path && !(h->path = strdup(path))) {
        TB_ERR("out of memory");
        free(h);
        return NULL;
    }
    h->shared = shared;
    h->geo = *geo;
    h->data = (char *)shared + geo->data_off;
    h->backing_fd = fd;
    h->notify_fd = -1;
    h->auto_notify = auto_notify;
    tb_refresh_pid(h);
    return h;
}

static int tb_validate(TbShared *shared, size_t map_size, TbGeometry *geo, char *errbuf) {
    TbHeader *hdr = &shared->hdr;
    uint32_t magic = __atomic_load_n(&hdr->magic, __ATOMIC_ACQUIRE);
    uint32_t version = hdr->version;
    if (magic != TB_MAGIC || (version != TB_VERSION && version != TB_STRUCT_VERSION) ||
        hdr->total_size != map_size) {
        TB_ERR("invalid triple buffer file");
        return 0;
    }
    geo->layout = hdr->layout;
    uint64_t frame_bytes = 0;
    if (version == TB_STRUCT_VERSION) {
        geo->nfields = hdr->nfields;
        frame_bytes = hdr->frame_bytes;
        if (!geo->nfields || geo->nfields > TB_MAX_FIELDS ||
            geo->nfields > (map_size - sizeof(TbShared)) / sizeof(TbField)) {
            TB_ERR("invalid field table size");
            return 0;
        }
        if (!tb_copy_fields(geo, shared + 1, errbuf)) return 0;
    }
    if (!tb_geometry(geo, 1, errbuf)) return 0;
    if (geo->total_size != map_size || (geo->nfields && geo->frame_bytes != frame_bytes)) {
        TB_ERR("invalid triple buffer size");
        return 0;
    }
    return 1;
}

static TbHandle *tb_map(int fd, size_t size, const char *path, const TbGeometry *requested,
                        int init, int auto_notify, char *errbuf) {
    TbShared *shared = mmap(NULL, size, PROT_READ | PROT_WRITE,
                            MAP_SHARED | (fd < 0 ? MAP_ANONYMOUS : 0), fd, 0);
    if (shared == MAP_FAILED) {
        TB_ERR("mmap: %s", strerror(errno));
        return NULL;
    }
    TbGeometry geo = {0};
    int owned_fd = -1;
    if (init) {
        geo = *requested;
        if (geo.nfields && !tb_copy_fields(&geo, requested->fields, errbuf)) goto fail;
    } else {
        if (!tb_validate(shared, size, &geo, errbuf)) goto fail;
        if (requested && !tb_same_geometry(&geo, requested)) {
            TB_ERR("triple buffer geometry mismatch");
            goto fail;
        }
    }
    if (fd >= 0 && !path) {
        owned_fd = fcntl(fd, F_DUPFD_CLOEXEC, 0);
        if (owned_fd < 0) {
            TB_ERR("fcntl: %s", strerror(errno));
            goto fail;
        }
    }
    TbHandle *h = tb_setup(shared, &geo, path, owned_fd, auto_notify, errbuf);
    if (!h) goto fail;
    if (init) tb_init(shared, &geo);
    return h;

fail:
    if (owned_fd >= 0) close(owned_fd);
    munmap(shared, size);
    free(geo.fields);
    return NULL;
}

static TbHandle *tb_create(const char *path, const TbGeometry *geo, mode_t mode,
                           int auto_notify, char *errbuf) {
    if (!path) {
        if (geo) return tb_map(-1, geo->total_size, NULL, geo, 1, auto_notify, errbuf);
        TB_ERR("dtype and shape or layout required for an anonymous buffer");
        return NULL;
    }
    int fd = tb_secure_open(path, mode, geo != NULL, errbuf);
    if (fd < 0) return NULL;

    struct stat st;
    TbHandle *h = NULL;
    if (flock(fd, LOCK_EX) != 0) {
        TB_ERR("flock: %s", strerror(errno));
        close(fd);
        return NULL;
    }
    if (fstat(fd, &st) != 0) {
        TB_ERR("fstat: %s", strerror(errno));
        goto done;
    }
    if (!S_ISREG(st.st_mode)) {
        TB_ERR("%s: not a regular file", path);
        goto done;
    }
    int init = st.st_size == 0;
    if (!init && st.st_size >= (off_t)sizeof(uint32_t)) {
        uint32_t magic;
        if (pread(fd, &magic, sizeof magic, 0) != sizeof magic) {
            TB_ERR("%s: cannot read triple buffer magic", path);
            goto done;
        }
        init = magic == 0;
    }
    if (init) {
        if (!geo) {
            TB_ERR("%s: dtype and shape or layout required to initialize buffer", path);
            goto done;
        }
        if (st.st_uid != geteuid() || fchmod(fd, mode) != 0) {
            TB_ERR("%s: refusing to initialize file not owned by us", path);
            goto done;
        }
        if (!tb_size_file(fd, geo->total_size, errbuf)) goto done;
    } else if (st.st_size < (off_t)sizeof(TbShared) || st.st_size > (off_t)TB_MAX_BYTES) {
        TB_ERR("invalid triple buffer size");
        goto done;
    }
    h = tb_map(fd, init ? geo->total_size : (size_t)st.st_size, path, geo,
               init, auto_notify, errbuf);
    if (!h && init && ftruncate(fd, 0) != 0)
        TB_ERR("%s: cannot reset incomplete triple buffer file: %s", path, strerror(errno));

done:
    /* The live mmap keeps the open file description referenced. */
    flock(fd, LOCK_UN);
    close(fd);
    return h;
}

static TbHandle *tb_create_memfd(const char *name, const TbGeometry *geo, int auto_notify,
                                 char *errbuf) {
    int fd = memfd_create(name ? name : "triplebuffer", MFD_CLOEXEC | MFD_ALLOW_SEALING);
    if (fd < 0) {
        TB_ERR("memfd_create: %s", strerror(errno));
        return NULL;
    }
    TbHandle *h = NULL;
    if (tb_size_file(fd, geo->total_size, errbuf)) {
        (void)fcntl(fd, F_ADD_SEALS, F_SEAL_SHRINK | F_SEAL_GROW);
        h = tb_map(fd, geo->total_size, NULL, geo, 1, auto_notify, errbuf);
    }
    close(fd);
    return h;
}

static TbHandle *tb_open_fd(int fd, char *errbuf) {
    struct stat st;
    uint32_t magic;
    if (fstat(fd, &st) != 0) {
        TB_ERR("fstat: %s", strerror(errno));
        return NULL;
    }
    if (!S_ISREG(st.st_mode) || st.st_size < (off_t)sizeof(TbShared) ||
        st.st_size > (off_t)TB_MAX_BYTES ||
        pread(fd, &magic, sizeof magic, 0) != sizeof magic || magic != TB_MAGIC) {
        TB_ERR("invalid triple buffer file");
        return NULL;
    }
    return tb_map(fd, (size_t)st.st_size, NULL, NULL, 0, 0, errbuf);
}

static uint64_t tb_bit(unsigned slot) {
    return UINT64_C(1) << slot;
}

static char *tb_data(TbHandle *h, unsigned slot) {
    return h->data + h->geo.stride * slot;
}

static uint64_t tb_seq(TbHandle *h) {
    return __atomic_load_n(&h->shared->hdr.seq, __ATOMIC_SEQ_CST);
}

static void tb_wake(uint32_t *word) {
    __atomic_add_fetch(word, 1, __ATOMIC_RELEASE);
    syscall(SYS_futex, word, FUTEX_WAKE, INT_MAX, NULL, NULL, 0);
}

static double tb_now(void) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    return (double)now.tv_sec + (double)now.tv_nsec / 1e9;
}

static int tb_wait(uint32_t *word, uint32_t observed, double remaining) {
    /* A dead owner cannot send a wakeup. */
    double slice = remaining < 0 || remaining > 0.05 ? 0.05 : remaining;
    struct timespec timeout = { 0, (long)(slice * 1e9) };
#ifdef TB_TEST_HOOKS
    if (getenv("TB_TEST_SIGNAL_BEFORE_WAIT")) raise(SIGUSR1);
#endif
    return syscall(SYS_futex, word, FUTEX_WAIT, observed, &timeout, NULL, 0);
}

static int tb_pid_alive(uint32_t pid) {
    return pid && (kill((pid_t)pid, 0) == 0 || errno == EPERM);
}

static int tb_owner_dead(TbHandle *h, uint64_t owner) {
    uint32_t pid = (uint32_t)(owner & TB_PID_MASK);
    return pid != h->pid && !tb_pid_alive(pid);
}

static int tb_take_owner(TbHandle *h, uint64_t *word, uint64_t observed) {
    /* The epoch prevents a delayed recovery CAS from taking a new claim. */
    uint64_t epoch = __atomic_add_fetch(&h->shared->hdr.owner_epoch, 1, __ATOMIC_RELAXED);
    uint64_t owner = (epoch << TB_PID_BITS) | h->pid;
    return __atomic_compare_exchange_n(word, &observed, owner, 0, __ATOMIC_ACQ_REL, __ATOMIC_RELAXED);
}

static void tb_clear_reader(TbReader *reader) {
    __atomic_store_n(&reader->mask, 0, __ATOMIC_SEQ_CST);
    __atomic_store_n(&reader->owner, 0, __ATOMIC_RELEASE);
}

static int tb_reader_slot(TbHandle *h) {
    if (h->reader >= 0) return h->reader;
    TbReader *readers = h->shared->readers;
    for (int i = 0; i < TB_READER_SLOTS; i++) {
        if (!__atomic_load_n(&readers[i].owner, __ATOMIC_RELAXED) &&
            tb_take_owner(h, &readers[i].owner, 0))
            return h->reader = i;
    }
    for (int i = 0; i < TB_READER_SLOTS; i++) {
        uint64_t owner = __atomic_load_n(&readers[i].owner, __ATOMIC_ACQUIRE);
        if ((!owner || tb_owner_dead(h, owner)) && tb_take_owner(h, &readers[i].owner, owner)) {
            if (owner) {
                __atomic_store_n(&readers[i].mask, 0, __ATOMIC_SEQ_CST);
                __atomic_add_fetch(&h->shared->hdr.recoveries, 1, __ATOMIC_RELAXED);
                tb_wake(&h->shared->hdr.slot_wake);
            }
            return h->reader = i;
        }
    }
    return -1;
}

static void tb_reap_readers(TbHandle *h) {
    for (int i = 0; i < TB_READER_SLOTS; i++) {
        TbReader *reader = &h->shared->readers[i];
        uint64_t owner = __atomic_load_n(&reader->owner, __ATOMIC_ACQUIRE);
        if (owner && tb_owner_dead(h, owner) && tb_take_owner(h, &reader->owner, owner)) {
            tb_clear_reader(reader);
            __atomic_add_fetch(&h->shared->hdr.recoveries, 1, __ATOMIC_RELAXED);
        }
    }
}

static int tb_free_frame(TbHandle *h, uint64_t seq) {
    uint64_t pinned = 0;
    for (int i = 0; i < TB_READER_SLOTS; i++)
        pinned |= __atomic_load_n(&h->shared->readers[i].mask, __ATOMIC_SEQ_CST);
    for (unsigned i = 0; i < h->geo.layout.slots; i++) {
        uint64_t frame_seq = __atomic_load_n(&h->shared->frames[i].seq, __ATOMIC_SEQ_CST);
        if (!(pinned & tb_bit(i)) &&
            (!frame_seq || (frame_seq <= seq && seq - frame_seq >= h->geo.layout.keep)))
            return (int)i;
    }
    return -1;
}

static int tb_try_writer(TbHandle *h, uint32_t observed) {
    TbHeader *hdr = &h->shared->hdr;
    if (h->claimed >= 0) return -1;
    uint64_t owner = __atomic_load_n(&hdr->writer, __ATOMIC_ACQUIRE);
    if (owner && !tb_owner_dead(h, owner)) return -1;
    if (!tb_take_owner(h, &hdr->writer, owner)) return -1;

    uint64_t seq = tb_seq(h);
    if (owner) {
        /* A writer killed before the head store can leave one staged sequence. */
        for (unsigned i = 0; i < h->geo.layout.slots; i++) {
            uint64_t *frame_seq = &h->shared->frames[i].seq;
            if (__atomic_load_n(frame_seq, __ATOMIC_SEQ_CST) > seq)
                __atomic_store_n(frame_seq, 0, __ATOMIC_SEQ_CST);
        }
        __atomic_add_fetch(&hdr->recoveries, 1, __ATOMIC_RELAXED);
    }
    int slot = tb_free_frame(h, seq);
    if (slot < 0) {
        tb_reap_readers(h);
        slot = tb_free_frame(h, seq);
    }
    if (slot < 0) {
#ifdef TB_TEST_HOOKS
        if (getenv("TB_TEST_STOP_AFTER_SCAN")) raise(SIGSTOP);
#endif
        __atomic_store_n(&hdr->writer, 0, __ATOMIC_SEQ_CST);
        /* A release during the scan may have a waiter that saw the gate held. */
        if (__atomic_load_n(&hdr->slot_wake, __ATOMIC_SEQ_CST) != observed)
            tb_wake(&hdr->slot_wake);
    }
    return h->claimed = slot;
}

static void tb_end_claim(TbHandle *h) {
    h->claimed = -1;
    __atomic_store_n(&h->shared->hdr.writer, 0, __ATOMIC_RELEASE);
    tb_wake(&h->shared->hdr.slot_wake);
}

static int tb_create_eventfd(TbHandle *h) {
    if (h->notify_fd >= 0) return h->notify_fd;
    int fd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
    if (fd >= 0) h->notify_fd = fd;
    return fd;
}

static int tb_notify(TbHandle *h) {
    if (h->notify_fd < 0) return 0;
    uint64_t count = 1;
    return write(h->notify_fd, &count, sizeof count) == sizeof count;
}

static int tb_consume(TbHandle *h, uint64_t *count) {
    return h->notify_fd >= 0 && read(h->notify_fd, count, sizeof *count) == sizeof *count;
}

static void tb_publish(TbHandle *h, unsigned slot, uint64_t seq, double timestamp) {
    TbFrame *frame = &h->shared->frames[slot];
    frame->timestamp = timestamp;
    __atomic_store_n(&frame->seq, seq, __ATOMIC_SEQ_CST);
#ifdef TB_TEST_HOOKS
    if (getenv("TB_TEST_STOP_BEFORE_COMMIT")) raise(SIGSTOP);
#endif
    __atomic_store_n(&h->shared->hdr.seq, seq, __ATOMIC_SEQ_CST);
    tb_end_claim(h);
    tb_wake(&h->shared->hdr.pub_wake);
    if (h->auto_notify) tb_notify(h);
}

static void tb_drop_reader(TbHandle *h) {
    tb_clear_reader(&h->shared->readers[h->reader]);
    h->reader = -1;
    tb_wake(&h->shared->hdr.slot_wake);
}

static int tb_acquire(TbHandle *h, unsigned limit, TbAcquired *frames) {
    if (!limit) return 0;
    for (;;) {
        uint64_t seq = tb_seq(h);
        if (!seq) return 0;
        unsigned want = seq < limit ? (unsigned)seq : limit;
        for (unsigned i = 0; i < limit; i++) frames[i].slot = -1;
        uint64_t mask = 0;
        unsigned found = 0;
        for (unsigned slot = 0; slot < h->geo.layout.slots; slot++) {
            uint64_t frame_seq = __atomic_load_n(&h->shared->frames[slot].seq, __ATOMIC_SEQ_CST);
            if (!frame_seq || frame_seq > seq || seq - frame_seq >= limit) continue;
            TbAcquired *out = &frames[seq - frame_seq];
            if (out->slot >= 0) continue;
            out->slot = (int)slot;
            out->seq = frame_seq;
            mask |= tb_bit(slot);
            found++;
        }
        if (found != want) {
            if (tb_seq(h) != seq) continue;
            return -2;
        }
        for (unsigned i = 0; i < limit && frames[i].slot >= 0; i++)
            if (h->depth[frames[i].slot] == UINT32_MAX) return -3;

        int reader = tb_reader_slot(h);
        if (reader < 0) return -1;
        uint64_t *held = &h->shared->readers[reader].mask;
        __atomic_store_n(held, h->held | mask, __ATOMIC_SEQ_CST);
        /* A pin from an old head cannot be used after that head advances. */
        if (tb_seq(h) == seq) {
            h->held |= mask;
            for (unsigned i = 0; i < limit && frames[i].slot >= 0; i++) {
                unsigned slot = (unsigned)frames[i].slot;
                h->depth[slot]++;
                frames[i].timestamp = h->shared->frames[slot].timestamp;
            }
            return (int)found;
        }
        if (h->held) {
            __atomic_store_n(held, h->held, __ATOMIC_SEQ_CST);
            tb_wake(&h->shared->hdr.slot_wake);
        } else {
            tb_drop_reader(h);
        }
    }
}

static void tb_release(TbHandle *h, unsigned slot) {
    if (--h->depth[slot]) return;
    h->held &= ~tb_bit(slot);
    if (!h->held) {
        tb_drop_reader(h);
    } else {
        __atomic_store_n(&h->shared->readers[h->reader].mask, h->held, __ATOMIC_SEQ_CST);
        tb_wake(&h->shared->hdr.slot_wake);
    }
}

static void tb_destroy(TbHandle *h) {
    tb_refresh_pid(h);
    if (h->claimed >= 0) tb_end_claim(h);
    if (h->reader >= 0) tb_drop_reader(h);
    if (h->notify_fd >= 0) close(h->notify_fd);
    if (h->backing_fd >= 0) close(h->backing_fd);
    munmap(h->shared, h->geo.total_size);
    free(h->geo.fields);
    free(h->path);
    free(h);
}

#endif
