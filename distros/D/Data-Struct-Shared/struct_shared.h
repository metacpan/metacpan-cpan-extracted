#ifndef STRUCT_SHARED_H
#define STRUCT_SHARED_H

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <linux/futex.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/file.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

#define ST_MAGIC UINT32_C(0x53545231)
#define ST_VERSION 1
#define ST_MAX_FIELDS 4096
#define ST_MAX_NAME 255
#define ST_MAX_DIMS 8
#define ST_MAX_STR 4096
#define ST_ERR_BUFLEN 256
#define ST_LARGE_ARRAY 4096
#define ST_MAX_ALIGN 65536
#define ST_ERR(...) snprintf(errbuf, ST_ERR_BUFLEN, __VA_ARGS__)

enum {
    ST_I8, ST_I16, ST_I32, ST_I64, ST_U8, ST_U16, ST_U32, ST_U64,
    ST_F32, ST_F64, ST_STR, ST_NTYPES
};

static const char *const st_types[] =
    { "i8", "i16", "i32", "i64", "u8", "u16", "u32", "u64", "f32", "f64", "str" };
static const uint8_t st_width[] = { 1, 2, 4, 8, 1, 2, 4, 8, 4, 8 };

typedef struct {
    uint32_t magic, version;
    uint64_t total;
    uint32_t nfields, desc_bytes;
    uint64_t seq;
    uint32_t owner, generation, page_align;
    uint32_t owner_waiters, generation_waiters;
    char reserved[12];
} StructHeader;

typedef struct {
    uint8_t dtype, ndim;
    uint16_t name_len;
    uint32_t str_cap;
} StructDesc;

typedef struct {
    StructDesc desc;
    uint64_t dims[ST_MAX_DIMS];
    char name[ST_MAX_NAME + 1];
    size_t offset, bytes;
} StructField;

typedef struct {
    uint32_t nfields, nscalars, desc_bytes, page_align;
    size_t total;
    StructField fields[];
} StructLayout;

typedef struct {
    StructHeader *hdr;
    StructLayout *layout;
    char *path;
    int backing_fd, notify_fd, auto_notify;
    uint32_t cached_pid, cached_fork_gen, refs;
} StructHandle;

typedef struct {
    uint64_t bits;
    char bytes[];
} StructValue;

_Static_assert(sizeof(StructHeader) == 64 && sizeof(StructDesc) == 8, "struct file format");
_Static_assert(sizeof(off_t) >= 8, "64-bit file offsets required");
_Static_assert(__atomic_always_lock_free(8, 0) && __atomic_always_lock_free(4, 0) &&
               __atomic_always_lock_free(2, 0) && __atomic_always_lock_free(1, 0),
               "lock-free integer atomics required");

static inline size_t st_align(size_t n, size_t alignment) {
    return (n + alignment - 1) & ~(alignment - 1);
}

static inline size_t st_layout_size(uint32_t nfields) {
    return sizeof(StructLayout) + nfields * sizeof(StructField);
}

static inline size_t st_desc_size(const StructDesc *d) {
    return sizeof(*d) + d->ndim * sizeof(uint64_t) + d->name_len;
}

static inline size_t st_value_size(const StructField *f) {
    return sizeof(uint64_t) + st_align(f->desc.str_cap, sizeof(uint64_t));
}

static int st_find(const StructLayout *layout, uint32_t limit, const char *name, size_t len) {
    for (uint32_t i = 0; i < limit; i++) {
        const StructField *f = &layout->fields[i];
        if (f->desc.name_len == len && !memcmp(f->name, name, len)) return (int)i;
    }
    return -1;
}

static int st_geometry(StructLayout *layout, uint32_t page_size, char *errbuf) {
    size_t desc_bytes = 0;
    layout->nscalars = 0;
    for (uint32_t i = 0; i < layout->nfields; i++) {
        const StructField *f = &layout->fields[i];
        const StructDesc *d = &f->desc;
        if (d->dtype >= ST_NTYPES || d->ndim > ST_MAX_DIMS || !d->name_len ||
            d->name_len > ST_MAX_NAME || memchr(f->name, 0, d->name_len) ||
            (d->dtype == ST_STR ? (d->ndim || !d->str_cap || d->str_cap > ST_MAX_STR)
                                : d->str_cap != 0)) {
            ST_ERR("invalid field descriptor");
            return 0;
        }
        if (st_find(layout, i, f->name, d->name_len) >= 0) {
            ST_ERR("duplicate field '%s'", f->name);
            return 0;
        }
        desc_bytes += st_desc_size(d);
        layout->nscalars += !d->ndim;
    }

    size_t end = sizeof(StructHeader) + desc_bytes;
    for (uint32_t i = 0; i < layout->nfields; i++) {
        StructField *f = &layout->fields[i];
        const StructDesc *d = &f->desc;
        size_t align, bytes;
        if (d->dtype == ST_STR) {
            align = 8;
            bytes = sizeof(uint64_t) + 2 * st_align(d->str_cap, 8);
        } else {
            bytes = st_width[d->dtype];
            for (uint8_t j = 0; j < d->ndim; j++) {
                if (!f->dims[j] || f->dims[j] > PTRDIFF_MAX / bytes) {
                    ST_ERR("invalid shape or size overflow for '%s'", f->name);
                    return 0;
                }
                bytes *= f->dims[j];
            }
            align = d->ndim ? (bytes >= ST_LARGE_ARRAY ? layout->page_align : 64) : bytes;
        }
        size_t offset = st_align(end, align);
        if (offset > PTRDIFF_MAX || bytes > (size_t)PTRDIFF_MAX - offset) {
            ST_ERR("layout size overflow");
            return 0;
        }
        if (d->ndim && bytes >= ST_LARGE_ARRAY && offset % page_size) {
            ST_ERR("array '%s' is not aligned to the local page size", f->name);
            return 0;
        }
        f->offset = offset;
        f->bytes = bytes;
        end = offset + bytes;
    }
    layout->desc_bytes = (uint32_t)desc_bytes;
    layout->total = end;
    return 1;
}

static inline uint32_t st_page_size(void) {
    long size = sysconf(_SC_PAGESIZE);
    return size >= ST_LARGE_ARRAY && size <= ST_MAX_ALIGN && !(size & (size - 1))
        ? (uint32_t)size : 0;
}

static void st_init_header(StructHeader *hdr, const StructLayout *layout) {
    hdr->version = ST_VERSION;
    hdr->total = layout->total;
    hdr->nfields = layout->nfields;
    hdr->desc_bytes = layout->desc_bytes;
    hdr->page_align = layout->page_align;
    char *p = (char *)(hdr + 1);
    for (uint32_t i = 0; i < layout->nfields; i++) {
        const StructField *f = &layout->fields[i];
        size_t dims_bytes = f->desc.ndim * sizeof(uint64_t);
        memcpy(p, &f->desc, sizeof(f->desc));
        p += sizeof(f->desc);
        memcpy(p, f->dims, dims_bytes);
        p += dims_bytes;
        memcpy(p, f->name, f->desc.name_len);
        p += f->desc.name_len;
    }
    __atomic_store_n(&hdr->magic, ST_MAGIC, __ATOMIC_RELEASE);
}

static int st_pread(int fd, void *buf, size_t bytes, off_t off) {
    char *p = (char *)buf;
    while (bytes) {
        ssize_t n = pread(fd, p, bytes, off);
        if (n == 0) { errno = EINVAL; return -1; }
        if (n < 0) {
            if (errno == EINTR) continue;
            return -1;
        }
        p += n;
        off += n;
        bytes -= (size_t)n;
    }
    return 0;
}

static StructLayout *st_read_layout(int fd, off_t size, char *errbuf) {
    StructHeader hdr;
    uint32_t page_size = st_page_size();
    if (!page_size || size < (off_t)sizeof(hdr) || size > PTRDIFF_MAX ||
        st_pread(fd, &hdr, sizeof(hdr), 0) < 0 || hdr.magic != ST_MAGIC ||
        hdr.version != ST_VERSION || hdr.total != (uint64_t)size ||
        !hdr.nfields || hdr.nfields > ST_MAX_FIELDS || hdr.page_align < ST_LARGE_ARRAY ||
        hdr.page_align > ST_MAX_ALIGN || (hdr.page_align & (hdr.page_align - 1)) ||
        hdr.desc_bytes < hdr.nfields * (sizeof(StructDesc) + 1) ||
        hdr.desc_bytes > hdr.nfields * (sizeof(StructDesc) + ST_MAX_DIMS * 8 + ST_MAX_NAME) ||
        hdr.desc_bytes > (uint64_t)size - sizeof(hdr)) {
        ST_ERR("invalid struct header");
        return NULL;
    }

    StructLayout *layout = calloc(1, st_layout_size(hdr.nfields));
    char *desc = malloc(hdr.desc_bytes);
    if (!desc || !layout) {
        ST_ERR("out of memory");
        goto fail;
    }
    if (st_pread(fd, desc, hdr.desc_bytes, sizeof(hdr)) < 0) goto invalid;
    layout->nfields = hdr.nfields;
    layout->page_align = hdr.page_align;
    size_t left = hdr.desc_bytes;
    const char *p = desc;
    for (uint32_t i = 0; i < layout->nfields; i++) {
        StructField *f = &layout->fields[i];
        if (left < sizeof(f->desc)) goto invalid;
        memcpy(&f->desc, p, sizeof(f->desc));
        size_t width = st_desc_size(&f->desc);
        if (f->desc.ndim > ST_MAX_DIMS || f->desc.name_len > ST_MAX_NAME || width > left)
            goto invalid;
        size_t dims_bytes = f->desc.ndim * sizeof(uint64_t);
        memcpy(f->dims, p + sizeof(f->desc), dims_bytes);
        memcpy(f->name, p + sizeof(f->desc) + dims_bytes, f->desc.name_len);
        p += width;
        left -= width;
    }
    if (left || !st_geometry(layout, page_size, errbuf) || layout->total != (size_t)size)
        goto invalid;
    free(desc);
    return layout;

invalid:
    ST_ERR("invalid struct layout");
fail:
    free(desc);
    free(layout);
    return NULL;
}

static int st_same_layout(const StructLayout *a, const StructLayout *b) {
    if (a->nfields != b->nfields) return 0;
    for (uint32_t i = 0; i < a->nfields; i++) {
        const StructField *x = &a->fields[i], *y = &b->fields[i];
        if (memcmp(&x->desc, &y->desc, sizeof(x->desc)) ||
            memcmp(x->name, y->name, x->desc.name_len) ||
            memcmp(x->dims, y->dims, x->desc.ndim * sizeof(uint64_t))) return 0;
    }
    return 1;
}

static uint32_t st_fork_gen = 1;
static pthread_once_t st_atfork_once = PTHREAD_ONCE_INIT;
static int st_atfork_error;

static void st_on_fork_child(void) {
    __atomic_add_fetch(&st_fork_gen, 1, __ATOMIC_RELAXED);
}

static void st_atfork_init(void) {
    st_atfork_error = pthread_atfork(NULL, NULL, st_on_fork_child);
}

static inline uint32_t st_pid(StructHandle *h) {
    uint32_t gen = __atomic_load_n(&st_fork_gen, __ATOMIC_RELAXED);
    if (h->cached_fork_gen != gen) {
        h->cached_pid = (uint32_t)getpid();
        h->cached_fork_gen = gen;
    }
    return h->cached_pid;
}

static StructHandle *st_setup(const StructLayout *layout, const char *path, char *errbuf) {
    pthread_once(&st_atfork_once, st_atfork_init);
    if (st_atfork_error) {
        ST_ERR("pthread_atfork: %s", strerror(st_atfork_error));
        return NULL;
    }
    StructHandle *h = calloc(1, sizeof(*h));
    if (h) {
        h->layout = malloc(st_layout_size(layout->nfields));
        h->path = path ? strdup(path) : NULL;
        if (h->layout && (!path || h->path)) {
            memcpy(h->layout, layout, st_layout_size(layout->nfields));
            h->notify_fd = h->backing_fd = -1;
            h->refs = 1;
            return h;
        }
        free(h->layout);
        free(h->path);
        free(h);
    }
    ST_ERR("out of memory");
    return NULL;
}

static void st_release(StructHandle *h) {
    if (__atomic_sub_fetch(&h->refs, 1, __ATOMIC_ACQ_REL)) return;
    if (h->hdr) munmap(h->hdr, h->layout->total);
    if (h->notify_fd >= 0) close(h->notify_fd);
    if (h->backing_fd >= 0) close(h->backing_fd);
    free(h->layout);
    free(h->path);
    free(h);
}

static int st_map(StructHandle *h, int fd, char *errbuf) {
    int flags = fd >= 0 ? MAP_SHARED : MAP_SHARED | MAP_ANONYMOUS;
    void *base = mmap(NULL, h->layout->total, PROT_READ | PROT_WRITE, flags, fd, 0);
    if (base == MAP_FAILED) {
        ST_ERR("mmap: %s", strerror(errno));
        return 0;
    }
    h->hdr = base;
    return 1;
}

static int st_secure_open(const char *path, mode_t mode, int create, char *errbuf) {
    int fd;
    if (create) {
        for (int i = 0; i < 100; i++) {
            fd = open(path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode);
            if (fd >= 0) return fd;
            if (errno != EEXIST) break;
            fd = open(path, O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
            if (fd >= 0) return fd;
            if (errno != ENOENT) break;
        }
    } else {
        fd = open(path, O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
        if (fd >= 0) return fd;
    }
    ST_ERR("open %s: %s", path, strerror(errno));
    return -1;
}

static int st_reserve(int fd, size_t size, char *errbuf) {
    if (ftruncate(fd, (off_t)size) < 0) {
        ST_ERR("ftruncate: %s", strerror(errno));
        return 0;
    }
    sigset_t all, old;
    sigfillset(&all);
    int masked = pthread_sigmask(SIG_BLOCK, &all, &old) == 0;
    int e;
    do e = posix_fallocate(fd, 0, (off_t)size); while (e == EINTR);
    if (masked) pthread_sigmask(SIG_SETMASK, &old, NULL);
    if (e == 0 || e == EOPNOTSUPP || e == EINVAL) return 1;
    ST_ERR("cannot reserve %zu bytes: %s", size, strerror(e));
    return 0;
}

static int st_magic_unset(int fd) {
    uint32_t magic = 0;
    ssize_t n;
    do n = pread(fd, &magic, sizeof(magic), offsetof(StructHeader, magic));
    while (n < 0 && errno == EINTR);
    return n >= 0 && magic == 0;
}

static StructHandle *st_attach(int fd, const char *path, off_t size,
                               const StructLayout *expected, char *errbuf) {
    StructLayout *layout = st_read_layout(fd, size, errbuf);
    if (!layout) return NULL;
    StructHandle *h = NULL;
    if (expected && !st_same_layout(expected, layout))
        ST_ERR("layout mismatch");
    else
        h = st_setup(layout, path, errbuf);
    free(layout);
    if (h && !st_map(h, fd, errbuf)) {
        st_release(h);
        return NULL;
    }
    return h;
}

static StructHandle *st_create(const char *path, const StructLayout *layout, mode_t mode,
                               char *errbuf) {
    if (!path) {
        if (!layout) { ST_ERR("layout is required"); return NULL; }
        StructHandle *h = st_setup(layout, NULL, errbuf);
        if (!h) return NULL;
        if (!st_map(h, -1, errbuf)) { st_release(h); return NULL; }
        st_init_header(h->hdr, layout);
        return h;
    }

    int fd = st_secure_open(path, mode, layout != NULL, errbuf);
    if (fd < 0) return NULL;
    StructHandle *h = NULL;
    struct stat st;
    if (fstat(fd, &st) < 0 || !S_ISREG(st.st_mode)) {
        ST_ERR("%s: expected a regular file", path);
        close(fd);
        return NULL;
    }
    if (flock(fd, LOCK_EX) < 0) {
        ST_ERR("flock: %s", strerror(errno));
        close(fd);
        return NULL;
    }
    if (fstat(fd, &st) < 0) { ST_ERR("fstat: %s", strerror(errno)); goto done; }

    if (st.st_size) {
        h = st_attach(fd, path, st.st_size, layout, errbuf);
        if (h || !layout || st.st_uid != geteuid() || !st_magic_unset(fd)) goto done;
        if (ftruncate(fd, 0) < 0) { ST_ERR("ftruncate: %s", strerror(errno)); goto done; }
        errbuf[0] = 0;
    }
    if (!layout) { ST_ERR("layout is required to initialize %s", path); goto done; }
    if (st.st_uid != geteuid() || fchmod(fd, mode) < 0) {
        ST_ERR("%s: refusing to initialize file", path);
        goto done;
    }
    h = st_setup(layout, path, errbuf);
    if (!h) goto done;
    if (!st_reserve(fd, layout->total, errbuf) || !st_map(h, fd, errbuf)) {
        if (ftruncate(fd, 0) < 0) { /* best effort */ }
        st_release(h);
        h = NULL;
        goto done;
    }
    st_init_header(h->hdr, layout);

done:
    flock(fd, LOCK_UN);
    close(fd);
    return h;
}

static StructHandle *st_create_memfd(const char *name, const StructLayout *layout, char *errbuf) {
    if (!layout) { ST_ERR("layout is required"); return NULL; }
    int fd = memfd_create(name ? name : "struct", MFD_CLOEXEC | MFD_ALLOW_SEALING);
    if (fd < 0) { ST_ERR("memfd_create: %s", strerror(errno)); return NULL; }
    StructHandle *h = st_setup(layout, NULL, errbuf);
    if (!h) { close(fd); return NULL; }
    h->backing_fd = fd;
    if (!st_reserve(fd, layout->total, errbuf) ||
        fcntl(fd, F_ADD_SEALS, F_SEAL_SHRINK | F_SEAL_GROW) < 0) {
        if (!errbuf[0]) ST_ERR("fcntl: %s", strerror(errno));
        st_release(h);
        return NULL;
    }
    if (!st_map(h, fd, errbuf)) { st_release(h); return NULL; }
    st_init_header(h->hdr, layout);
    return h;
}

static StructHandle *st_open_fd(int fd, char *errbuf) {
    int myfd = fcntl(fd, F_DUPFD_CLOEXEC, 0);
    if (myfd < 0) { ST_ERR("fcntl: %s", strerror(errno)); return NULL; }
    struct stat st;
    StructHandle *h = NULL;
    if (fstat(myfd, &st) < 0 || !S_ISREG(st.st_mode))
        ST_ERR("expected a regular file descriptor");
    else
        h = st_attach(myfd, NULL, st.st_size, NULL, errbuf);
    if (h) h->backing_fd = myfd;
    else close(myfd);
    return h;
}

static inline char *st_data(StructHandle *h, const StructField *f) {
    return (char *)h->hdr + f->offset;
}

static int st_pid_alive(uint32_t pid) {
    if (!pid || pid > INT_MAX || (kill((pid_t)pid, 0) < 0 && errno == ESRCH)) return 0;
    char path[32], buf[256];
    snprintf(path, sizeof(path), "/proc/%u/stat", (unsigned)pid);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 1;
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0) return 1;
    buf[n] = '\0';
    const char *rp = strrchr(buf, ')');
    return !(rp && rp + 2 < buf + n && rp[1] == ' ' && (rp[2] == 'Z' || rp[2] == 'X'));
}

static inline int st_futex_wait(uint32_t *word, uint32_t expected, const struct timespec *timeout) {
    if (syscall(SYS_futex, word, FUTEX_WAIT, expected, timeout, NULL, 0) < 0 &&
        errno != EAGAIN && errno != ETIMEDOUT) return -1;
    return 0;
}

static inline void st_futex_wake(uint32_t *word, int count) {
    syscall(SYS_futex, word, FUTEX_WAKE, count, NULL, NULL, 0);
}

/* Waiter counts are hints: a dead waiter leaves an overcount, which only costs a wake. */
static inline void st_waiters_add(uint32_t *count, int delta) {
    uint32_t n = __atomic_load_n(count, __ATOMIC_RELAXED);
    for (;;) {
        if (n == UINT32_MAX || (delta < 0 && !n)) return;
        if (__atomic_compare_exchange_n(count, &n, n + delta, 1,
                                        __ATOMIC_RELAXED, __ATOMIC_RELAXED)) return;
    }
}

static inline void st_wake_waiters(uint32_t *word, uint32_t *count, int wake) {
    __atomic_thread_fence(__ATOMIC_SEQ_CST);
    if (__atomic_load_n(count, __ATOMIC_RELAXED)) st_futex_wake(word, wake);
}

static const struct timespec st_lock_timeout = { 0, 50000000 };

static inline void st_cpu_relax(void) {
#if defined(__x86_64__) || defined(__i386__)
    __asm__ __volatile__("pause");
#elif defined(__aarch64__)
    __asm__ __volatile__("yield");
#endif
}

static int st_write_begin(StructHandle *h, uint64_t *seq) {
    StructHeader *hdr = h->hdr;
    uint32_t pid = st_pid(h);
    for (int spin = 0;; spin++) {
        uint32_t owner = 0;
        if (__atomic_compare_exchange_n(&hdr->owner, &owner, pid, 0,
                                        __ATOMIC_ACQUIRE, __ATOMIC_RELAXED))
            break;
        if (spin < 64) { st_cpu_relax(); continue; }
        st_waiters_add(&hdr->owner_waiters, 1);
        __atomic_thread_fence(__ATOMIC_SEQ_CST);
        long rc = 0;
        if (__atomic_load_n(&hdr->owner, __ATOMIC_RELAXED) == owner)
            rc = syscall(SYS_futex, &hdr->owner, FUTEX_WAIT, owner, &st_lock_timeout, NULL, 0);
        int err = errno;
        st_waiters_add(&hdr->owner_waiters, -1);
        if (rc < 0 && err != ETIMEDOUT && err != EAGAIN) { errno = err; return -1; }
        if (rc < 0 && err == ETIMEDOUT && (owner == pid || !st_pid_alive(owner)) &&
            __atomic_compare_exchange_n(&hdr->owner, &owner, pid, 0,
                                        __ATOMIC_ACQUIRE, __ATOMIC_RELAXED))
            break;
    }
    /* An odd sequence here was left by a writer that died mid-update. */
    uint64_t old = __atomic_load_n(&hdr->seq, __ATOMIC_RELAXED);
    *seq = (old & 1) ? old + 2 : old + 1;
    __atomic_store_n(&hdr->seq, *seq, __ATOMIC_RELAXED);
    __atomic_thread_fence(__ATOMIC_RELEASE);
    return 0;
}

static inline void st_write_end(StructHandle *h, uint64_t seq) {
    __atomic_store_n(&h->hdr->seq, seq + 1, __ATOMIC_RELEASE);
    __atomic_store_n(&h->hdr->owner, 0, __ATOMIC_RELEASE);
    st_wake_waiters(&h->hdr->owner, &h->hdr->owner_waiters, 1);
}

/* Readers never write the map, so they back off instead of parking on a futex. */
static int st_read_begin(StructHandle *h, uint64_t *seq, uint32_t *abandoned) {
    StructHeader *hdr = h->hdr;
    *abandoned = 0;
    for (unsigned spin = 0;; spin++) {
        *seq = __atomic_load_n(&hdr->seq, __ATOMIC_ACQUIRE);
        if (!(*seq & 1)) return 0;
        uint32_t owner = __atomic_load_n(&hdr->owner, __ATOMIC_ACQUIRE);
        if (spin < 128) { st_cpu_relax(); continue; }
        if (spin < 160) { sched_yield(); continue; }
        if ((spin & 63) == 32 && __atomic_load_n(&hdr->seq, __ATOMIC_ACQUIRE) == *seq &&
            !st_pid_alive(owner)) {
            *abandoned = owner;
            return 0;
        }
        struct timespec pause = { 0, 200000 };
        if (nanosleep(&pause, NULL) < 0 && errno == EINTR) return -1;
    }
}

static inline int st_read_valid(StructHandle *h, uint64_t seq, uint32_t abandoned) {
    return __atomic_load_n(&h->hdr->seq, __ATOMIC_ACQUIRE) == seq &&
           (!(seq & 1) || __atomic_load_n(&h->hdr->owner, __ATOMIC_ACQUIRE) == abandoned);
}

/* Payload acquire/release orders a reader that sees a new value after its odd sequence. */
#define ST_WIDTH_CASES(OP) \
    case 1: OP(uint8_t); break; \
    case 2: OP(uint16_t); break; \
    case 4: OP(uint32_t); break; \
    case 8: OP(uint64_t); break

static inline uint64_t st_load(const void *data, size_t width) {
#define ST_LOAD(T) return __atomic_load_n((const T *)data, __ATOMIC_ACQUIRE)
    switch (width) { ST_WIDTH_CASES(ST_LOAD); }
#undef ST_LOAD
    return 0;
}

static inline void st_store(void *data, size_t width, uint64_t bits) {
#define ST_STORE(T) __atomic_store_n((T *)data, (T)bits, __ATOMIC_RELEASE)
    switch (width) { ST_WIDTH_CASES(ST_STORE); }
#undef ST_STORE
}

static inline uint64_t st_add(void *data, size_t width, uint64_t delta) {
#define ST_ADD(T) return __atomic_add_fetch((T *)data, (T)delta, __ATOMIC_ACQ_REL)
    switch (width) { ST_WIDTH_CASES(ST_ADD); }
#undef ST_ADD
    return 0;
}

static inline int st_cas(void *data, size_t width, uint64_t old, uint64_t value) {
#define ST_CAS(T) do { \
    T expected = (T)old; \
    return __atomic_compare_exchange_n((T *)data, &expected, (T)value, 0, \
                                       __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE); \
} while (0)
    switch (width) { ST_WIDTH_CASES(ST_CAS); }
#undef ST_CAS
    return 0;
}

#undef ST_WIDTH_CASES

static void st_read_scalar(StructHandle *h, const StructField *f, StructValue *out) {
    const char *data = st_data(h, f);
    if (f->desc.dtype != ST_STR) {
        out->bits = st_load(data, f->bytes);
        return;
    }
    uint64_t mark = st_load(data, 8);
    size_t len = mark >> 1;
    if (len > f->desc.str_cap) len = f->desc.str_cap;
    out->bits = len;
    data += 8 + (mark & 1) * st_align(f->desc.str_cap, 8);
    for (size_t i = 0; i < len; i += 8) {
        uint64_t bits = st_load(data + i, 8);
        memcpy(out->bytes + i, &bits, 8);
    }
}

static void st_write_scalar(StructHandle *h, const StructField *f, const StructValue *value) {
    char *data = st_data(h, f);
    if (f->desc.dtype != ST_STR) {
        st_store(data, f->bytes, value->bits);
        return;
    }
    /* Publish the string length and bank together so a killed writer leaves an intact string. */
    uint64_t bank = (st_load(data, 8) & 1) ^ 1;
    char *dst = data + 8 + bank * st_align(f->desc.str_cap, 8);
    for (size_t i = 0; i < value->bits; i += 8) {
        uint64_t bits;
        memcpy(&bits, value->bytes + i, 8);
        st_store(dst + i, 8, bits);
    }
    st_store(data, 8, (value->bits << 1) | bank);
}

static int st_eventfd(StructHandle *h) {
    if (h->notify_fd < 0) h->notify_fd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
    return h->notify_fd;
}

static int st_notify(StructHandle *h) {
    if (h->notify_fd < 0) return 0;
    uint64_t one = 1;
    ssize_t n;
    do n = write(h->notify_fd, &one, sizeof(one)); while (n < 0 && errno == EINTR);
    return n == sizeof(one);
}

static int st_consume(StructHandle *h, uint64_t *count) {
    if (h->notify_fd < 0) return 0;
    ssize_t n;
    do n = read(h->notify_fd, count, sizeof(*count)); while (n < 0 && errno == EINTR);
    return n == sizeof(*count);
}

static inline uint32_t st_generation(StructHandle *h) {
    return __atomic_load_n(&h->hdr->generation, __ATOMIC_ACQUIRE);
}

static uint32_t st_touch(StructHandle *h) {
    uint32_t gen = __atomic_add_fetch(&h->hdr->generation, 1, __ATOMIC_ACQ_REL);
    st_wake_waiters(&h->hdr->generation, &h->hdr->generation_waiters, INT_MAX);
    if (h->auto_notify) st_notify(h);
    return gen;
}

static void st_make_deadline(double t, struct timespec *dl) {
    clock_gettime(CLOCK_MONOTONIC, dl);
    if (t > 1e9) t = 1e9;
    dl->tv_sec += (time_t)t;
    dl->tv_nsec += (long)((t - (time_t)t) * 1e9);
    if (dl->tv_nsec >= 1000000000L) { dl->tv_sec++; dl->tv_nsec -= 1000000000L; }
}

static int st_wait_change(StructHandle *h, uint32_t gen, const struct timespec *dl,
                          uint32_t *changed) {
    while ((*changed = st_generation(h)) == gen) {
        /* Recheck periodically if a publisher dies between the increment and wake. */
        struct timespec rem = { 1, 0 };
        if (dl) {
            struct timespec now;
            clock_gettime(CLOCK_MONOTONIC, &now);
            rem.tv_sec = dl->tv_sec - now.tv_sec;
            rem.tv_nsec = dl->tv_nsec - now.tv_nsec;
            if (rem.tv_nsec < 0) { rem.tv_sec--; rem.tv_nsec += 1000000000L; }
            if (rem.tv_sec < 0) return 0;
            if (rem.tv_sec >= 1) { rem.tv_sec = 1; rem.tv_nsec = 0; }
        }
        StructHeader *hdr = h->hdr;
        st_waiters_add(&hdr->generation_waiters, 1);
        __atomic_thread_fence(__ATOMIC_SEQ_CST);
        int rc = 0;
        if (st_generation(h) == gen) rc = st_futex_wait(&hdr->generation, gen, &rem);
        int err = errno;
        st_waiters_add(&hdr->generation_waiters, -1);
        if (rc < 0) { errno = err; return -1; }
    }
    return 1;
}

#endif
