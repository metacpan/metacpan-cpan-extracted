/*
 * ring.h -- Shared-memory fixed-size ring buffer for Linux
 *
 * Atomic circular buffer: writes overwrite oldest when full.
 * Readers access by relative position (0=latest) or absolute sequence.
 * No consumer tracking -- data persists until overwritten.
 *
 * v2 layout adds per-slot publication sequence (seqlock-per-slot), so
 * readers never observe a partially-written or cross-epoch torn slot:
 * read_seq / read_latest return 0 if the slot is mid-write or has been
 * overwritten to a different epoch. Safe under MPMC writers.
 *
 * Unlike Queue (consumed on read) or PubSub (subscription tracking),
 * RingBuffer is a simple overwriting circular window.
 */

#ifndef RING_H
#define RING_H

#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <sys/syscall.h>
#include <linux/futex.h>
#include <sys/eventfd.h>
#include <time.h>
#include <limits.h>
#include <signal.h>

#define RING_MAGIC       0x524E4732U  /* "RNG2" -- v2 layout: per-slot publication seq */
#define RING_VERSION     2
#define RING_ERR_BUFLEN  (PATH_MAX + 256)

#define RING_VAR_INT  0
#define RING_VAR_F64  1
#define RING_VAR_REC  2

/* Bounded wait for an abandoned WRITING mark (~2s, matches sister-module
 * SHM_LOCK_TIMEOUT_SEC). Without per-slot PID tracking we can't detect a
 * dead writer directly; instead, a writer that lands on a slot still odd
 * after this many monotonic-coarse ticks (seconds) assumes the prior
 * writer is dead/abandoned and CAS-takes the slot, overwriting any
 * partial data. Readers detect the epoch change via the seqlock retry. */
#define RING_WRITER_RECOVERY_SEC 2
#define RING_WAIT_RECHECK_SEC 2

#define RING_WRITER_PID_MASK   UINT32_C(0x003fffff)
#define RING_WRITER_EPOCH_STEP UINT32_C(0x00400000)
#define RING_WRITER_EPOCH_MASK UINT32_C(0x7fc00000)
#define RING_WRITER_WAITING    UINT32_C(0x80000000)

/* ================================================================
 * Header (128 bytes)
 * ================================================================ */

typedef struct {
    uint32_t magic;
    uint32_t version;
    uint32_t elem_size;
    uint32_t variant_id;
    uint64_t capacity;
    uint64_t total_size;
    uint64_t data_off;         /* 32: offset to data array */
    uint64_t seq_off;          /* 40: offset to per-slot publication seq array */
    uint8_t  _pad0[16];        /* 48-63 */

    uint64_t head;             /* 64: monotonic write cursor (next write position) */
    uint64_t count;            /* 72: total writes (for overwrite detection) */
    uint32_t waiters;          /* 80: blocked on new data */
    uint32_t wake_seq;         /* 84: FUTEX_WAIT target (avoids 64-bit count wraparound) */
    uint64_t stat_writes;      /* 88 */
    uint64_t stat_overwrites;  /* 96 */
    uint8_t  _pad2[24];        /* 104-127 */
} RingHeader;

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
_Static_assert(sizeof(RingHeader) == 128, "RingHeader must be 128 bytes");
#endif

typedef struct {
    uint64_t state;
    uint32_t pid;
    uint32_t reserved;
} RingWriter;

#if defined(__STDC_VERSION__) && __STDC_VERSION__ >= 201112L
_Static_assert(sizeof(RingWriter) == 16, "RingWriter must be 16 bytes");
#endif

typedef struct {
    RingHeader *hdr;
    uint8_t    *data;
    uint64_t   *seq;           /* per-slot publication sequence (cap entries) */
    RingWriter *writers;
    size_t      mmap_size;
    size_t      stride;
    uint32_t    elem_size;
    uint32_t    variant_id;
    uint64_t    capacity;      /* cached at attach; header is peer-writable */
    char       *path;
    int         notify_fd;
    int         backing_fd;
    bool        readonly;
} RingHandle;

/* ================================================================
 * Slot access
 * ================================================================ */

static inline uint8_t *ring_slot(RingHandle *h, uint64_t seq) {
    return h->data + (seq % h->capacity) * h->stride;
}

#ifndef MADV_WIPEONFORK
#define MADV_WIPEONFORK 18
#endif

typedef struct {
    uint32_t pidns;
    uint32_t pid;
} RingProcess;

static uint32_t ring_pidns(void) {
    struct stat st;
    return stat("/proc/self/ns/pid", &st) == 0 && (uint64_t)st.st_ino <= UINT32_MAX
        ? (uint32_t)st.st_ino : 0;
}

static RingProcess ring_self(void) {
    static RingProcess *cache;
    static bool uncached;
    RingProcess *saved = __atomic_load_n(&cache, __ATOMIC_ACQUIRE);
    if (saved) {
        uint32_t pid = __atomic_load_n(&saved->pid, __ATOMIC_ACQUIRE);
        if (pid) return (RingProcess){__atomic_load_n(&saved->pidns, __ATOMIC_RELAXED), pid};
    }
    RingProcess self = {ring_pidns(), (uint32_t)getpid()};
    if (!saved && !__atomic_load_n(&uncached, __ATOMIC_RELAXED)) {
        size_t len = sizeof(*saved);
        RingProcess *page = mmap(NULL, len, PROT_READ|PROT_WRITE, MAP_PRIVATE|MAP_ANONYMOUS, -1, 0);
        if (page != MAP_FAILED && madvise(page, len, MADV_WIPEONFORK) == 0) {
            if (__atomic_compare_exchange_n(&cache, &saved, page, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE))
                saved = page;
            else
                munmap(page, len);
        } else {
            if (page != MAP_FAILED) munmap(page, len);
            __atomic_store_n(&uncached, true, __ATOMIC_RELAXED);
        }
    }
    if (saved) {
        __atomic_store_n(&saved->pidns, self.pidns, __ATOMIC_RELAXED);
        __atomic_store_n(&saved->pid, self.pid, __ATOMIC_RELEASE);
    }
    return self;
}

typedef struct {
    uint64_t held;
    time_t   since;
} RingLockWait;

/* An owner whose PID namespace is unknown is probed only after holding the slot for a while. */
static inline bool ring_writer_dead(uint64_t state, uint32_t pidns, bool settled) {
    uint32_t owner = (uint32_t)state & RING_WRITER_PID_MASK;
    uint32_t owner_ns = (uint32_t)(state >> 32);
    bool same = pidns && owner_ns == pidns;
    bool unknown = !pidns || !owner_ns;
    return owner && (same || (unknown && settled)) &&
        kill((pid_t)owner, 0) == -1 && errno == ESRCH;
}

static bool ring_writer_settled(uint64_t state, uint32_t pidns, RingLockWait *wait) {
    if (pidns && (uint32_t)(state >> 32)) return false;
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC_COARSE, &now);
    uint64_t held = state & ~(uint64_t)RING_WRITER_WAITING;
    if (held != wait->held) { wait->held = held; wait->since = now.tv_sec; }
    return now.tv_sec - wait->since >= RING_WRITER_RECOVERY_SEC;
}

/* Returns EINTR after every interrupted or timed-out wait, so the caller can run signal handlers. */
static int ring_writer_lock(RingWriter *writer, RingLockWait *wait) {
    RingProcess self = ring_self();
    if (self.pid > RING_WRITER_PID_MASK) return EOVERFLOW;

    const struct timespec recheck = {0, 10000000};
    uint64_t state = __atomic_load_n(&writer->state, __ATOMIC_ACQUIRE);
    for (;;) {
        uint32_t owner = (uint32_t)state & RING_WRITER_PID_MASK;
        if (!owner || ring_writer_dead(state, self.pidns, ring_writer_settled(state, self.pidns, wait))) {
            /* Publish the PID, namespace and acquisition tag in the same CAS. */
            uint32_t epoch = ((uint32_t)state + RING_WRITER_EPOCH_STEP) & RING_WRITER_EPOCH_MASK;
            uint64_t next = ((uint64_t)self.pidns << 32) | epoch |
                (state & RING_WRITER_WAITING) | self.pid;
            if (__atomic_compare_exchange_n(&writer->state, &state, next, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
                __atomic_store_n(&writer->pid, self.pid, __ATOMIC_RELAXED);
                return 0;
            }
            continue;
        }
        uint64_t waiting = state | RING_WRITER_WAITING;
        if (waiting != state &&
            !__atomic_compare_exchange_n(&writer->state, &state, waiting, 0, __ATOMIC_ACQUIRE, __ATOMIC_ACQUIRE))
            continue;
        uint32_t pid = __atomic_load_n(&writer->pid, __ATOMIC_RELAXED);
        state = __atomic_load_n(&writer->state, __ATOMIC_ACQUIRE);
        if (state != waiting) continue;
        if (syscall(SYS_futex, &writer->pid, FUTEX_WAIT, pid, &recheck, NULL, 0) < 0) {
            if (errno == EINTR || errno == ETIMEDOUT) return EINTR;
            if (errno != EAGAIN) return errno;
        }
        state = __atomic_load_n(&writer->state, __ATOMIC_ACQUIRE);
    }
}

static inline void ring_writer_unlock(RingWriter *writer) {
    __atomic_store_n(&writer->pid, 0, __ATOMIC_RELAXED);
    uint64_t state = __atomic_fetch_and(&writer->state, RING_WRITER_EPOCH_MASK, __ATOMIC_RELEASE);
    if (state & RING_WRITER_WAITING)
        syscall(SYS_futex, &writer->pid, FUTEX_WAKE, INT_MAX, NULL, NULL, 0);
}

static int ring_store_record(RingHandle *h, uint64_t pos, const uint8_t *val, RingLockWait *wait) {
    uint64_t idx = pos % h->capacity;
    RingWriter *writer = &h->writers[idx];
    int err = ring_writer_lock(writer, wait);
    if (err) return err;

    uint64_t mark = (pos + 1) << 1;
    if ((__atomic_load_n(&h->seq[idx], __ATOMIC_RELAXED) & ~(uint64_t)1) <= mark) {
        __atomic_store_n(&h->seq[idx], mark | 1, __ATOMIC_RELAXED);
        uint64_t *slot = (uint64_t *)ring_slot(h, pos);
        for (size_t off = 0; off < h->elem_size; off += sizeof(*slot)) {
            uint64_t bits = 0;
            size_t bytes = h->elem_size - off;
            memcpy(&bits, val + off, bytes < sizeof(bits) ? bytes : sizeof(bits));
            __atomic_store_n(slot++, bits, __ATOMIC_RELEASE);
        }
        __atomic_store_n(&h->seq[idx], mark, __ATOMIC_RELEASE);
    }
    ring_writer_unlock(writer);
    return 0;
}

/* ================================================================
 * Write -- overwrites oldest when full, always succeeds
 *
 * Per-slot seq encoding (uint64_t, initial 0):
 *   bit 0 = 1 (odd): writer in progress for pos = (seq >> 1) - 1
 *   bit 0 = 0 (even): data for pos = (seq >> 1) - 1 is published and stable
 * Writers serialize on the slot via CAS (two writers at pos N and pos N+cap
 * racing on the same slot index). Readers use a seqlock-style double-load
 * to detect mid-write tearing.
 * ================================================================ */

static inline void ring_write_numeric(RingHandle *h, uint64_t pos, const void *val, uint32_t vlen) {
    uint64_t slot_idx = pos % h->capacity;
    uint64_t my_writing = ((pos + 1) << 1) | 1;   /* odd: writing for pos */
    uint64_t my_done    = (pos + 1) << 1;         /* even: pos is committed */

    /* CAS per-slot seq from a committed (even) mark to our writing-mark.
     * If another writer is in progress (odd), spin until they commit --
     * otherwise we'd race data writes to the same slot. If a newer writer
     * has already committed (seq >> 1 > pos+1), skip: their data wins.
     *
     * Bounded WRITING-wait for abandoned slots: a writer that CAS'd seq
     * even->odd but died before publishing would otherwise strand this
     * slot forever (every capacity-th write thereafter would spin). We
     * track wall-clock seconds via CLOCK_MONOTONIC_COARSE; if the slot
     * stays odd past RING_WRITER_RECOVERY_SEC the prior writer is treated
     * as abandoned and we CAS over its odd mark, overwriting any partial
     * data. Readers detect the epoch change via seqlock retry. */
    uint64_t cur = __atomic_load_n(&h->seq[slot_idx], __ATOMIC_ACQUIRE);
    int wrote = 0;
    time_t recovery_deadline = 0;  /* 0 = not yet armed (lazy syscall) */
    for (;;) {
        if (cur & 1) {
            /* In-progress writer's pos = (cur >> 1) - 1. If that pos is
             * past ours, their data supersedes ours -- skip entirely. */
            if ((cur >> 1) > pos + 1) break;
            /* Another writer owns the slot. Wait briefly; if it stays
             * odd past the deadline, take over (assume abandoned). */
            if (recovery_deadline == 0) {
                struct timespec ts;
                clock_gettime(CLOCK_MONOTONIC_COARSE, &ts);
                recovery_deadline = ts.tv_sec + RING_WRITER_RECOVERY_SEC;
            } else {
                struct timespec ts;
                clock_gettime(CLOCK_MONOTONIC_COARSE, &ts);
                if (ts.tv_sec >= recovery_deadline) {
                    /* CAS over the odd mark. If it succeeds, we own the
                     * slot and proceed to write. If it fails, someone
                     * else (the original writer or another recoverer)
                     * raced us -- reload and continue normally. */
                    if (__atomic_compare_exchange_n(&h->seq[slot_idx], &cur, my_writing,
                            0, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) {
                        wrote = 1; break;
                    }
                    /* CAS failed: cur is now refreshed by the CAS. Reset
                     * the deadline so we re-arm against the new state. */
                    recovery_deadline = 0;
                    continue;
                }
            }
            cur = __atomic_load_n(&h->seq[slot_idx], __ATOMIC_ACQUIRE);
            continue;
        }
        recovery_deadline = 0;  /* slot became even; abandon any recovery clock */
        uint64_t cur_committed = cur >> 1;
        if (cur_committed > pos + 1) break;   /* newer writer already here */
        if (__atomic_compare_exchange_n(&h->seq[slot_idx], &cur, my_writing,
                0, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) {
            wrote = 1; break;
        }
    }
    if (wrote) {
        /* Re-check ownership before touching the slot. If we stalled past
         * RING_WRITER_RECOVERY_SEC a recoverer took the slot over, wrote its
         * own value and committed it; our data is superseded. Writing here
         * would clobber a committed value, and the publish below would roll
         * the slot's epoch BACKWARDS to our stale mark -- which both loses the
         * newer write and leaves readers unable to match the slot at all. */
        if (__atomic_load_n(&h->seq[slot_idx], __ATOMIC_ACQUIRE) == my_writing) {
            uint64_t bits = 0;
            uint32_t cp = vlen < sizeof(bits) ? vlen : sizeof(bits);
            memcpy(&bits, val, cp);
            __atomic_store_n((uint64_t *)(h->data + slot_idx * h->elem_size), bits, __ATOMIC_RELEASE);
            /* Publish with a CAS, never a blind store: if ownership was lost
             * between the check above and here, the CAS simply fails and our
             * superseded write is dropped, instead of regressing seq. */
            uint64_t expect = my_writing;
            (void)__atomic_compare_exchange_n(&h->seq[slot_idx], &expect, my_done,
                    0, __ATOMIC_RELEASE, __ATOMIC_RELAXED);
        }
        /* A writer paused after the ownership check can still overwrite a
         * recovered payload if it resumes after the recovery timeout. */
    }
}

static inline void ring_publish(RingHandle *h) {
    RingHeader *hdr = h->hdr;
    /* Count publication and waiter registration share one seq-cst order. */
    uint64_t cnt = __atomic_add_fetch(&hdr->count, 1, __ATOMIC_SEQ_CST);
    if (cnt > h->capacity)
        __atomic_add_fetch(&hdr->stat_overwrites, 1, __ATOMIC_RELAXED);
    __atomic_add_fetch(&hdr->stat_writes, 1, __ATOMIC_RELAXED);
    if (__atomic_load_n(&hdr->waiters, __ATOMIC_SEQ_CST) > 0) {
        __atomic_add_fetch(&hdr->wake_seq, 1, __ATOMIC_RELEASE);
        syscall(SYS_futex, &hdr->wake_seq, FUTEX_WAKE, INT_MAX, NULL, NULL, 0);
    }
}

static inline uint64_t ring_claim(RingHandle *h) {
    return __atomic_fetch_add(&h->hdr->head, 1, __ATOMIC_ACQ_REL);
}

static inline uint64_t ring_write(RingHandle *h, const void *val, uint32_t vlen) {
    uint64_t pos = ring_claim(h);
    ring_write_numeric(h, pos, val, vlen);
    ring_publish(h);
    return pos;
}

static int ring_write_record(RingHandle *h, const void *val, uint64_t *pos) {
    RingLockWait wait = {0, 0};
    int err;
    *pos = ring_claim(h);
    while ((err = ring_store_record(h, *pos, val, &wait)) == EINTR)
        ;
    if (!err) ring_publish(h);
    return err;
}

/* ================================================================
 * Read -- by relative position (0=latest) or absolute sequence
 * ================================================================ */

/* Read by absolute sequence number. Returns 1 if data for that seq was
 * observed intact, 0 if not-yet-written / overwritten / mid-write. */
static inline int ring_read_seq(RingHandle *h, uint64_t seq, void *out) {
    uint64_t head = __atomic_load_n(&h->hdr->head, __ATOMIC_ACQUIRE);
    if (seq >= head) return 0;  /* not yet written */
    uint64_t oldest = (head > h->capacity) ? head - h->capacity : 0;
    if (seq < oldest) return 0;  /* already overwritten */

    uint64_t slot_idx = seq % h->capacity;
    uint64_t expected = (seq + 1) << 1;  /* even mark: pos=seq committed */

    for (int retry = 0; retry < 8; retry++) {
        uint64_t s1 = __atomic_load_n(&h->seq[slot_idx], __ATOMIC_ACQUIRE);
        if (s1 & 1) continue;           /* writer in progress: spin and retry */
        if (s1 != expected) return 0;   /* stale epoch (overwritten) */
        /* The payload acquire orders the epoch re-check after the value load. */
        uint64_t *slot = (uint64_t *)(h->data + slot_idx * h->stride);
        if (h->variant_id != RING_VAR_REC) {
            uint64_t bits = __atomic_load_n(slot, __ATOMIC_ACQUIRE);
            if (s1 == __atomic_load_n(&h->seq[slot_idx], __ATOMIC_RELAXED)) {
                memcpy(out, &bits, sizeof(bits));
                return 1;
            }
            continue;
        }
        for (size_t off = 0; off < h->elem_size; off += sizeof(*slot)) {
            uint64_t bits = __atomic_load_n(slot++, __ATOMIC_ACQUIRE);
            size_t bytes = h->elem_size - off;
            memcpy((uint8_t *)out + off, &bits, bytes < sizeof(bits) ? bytes : sizeof(bits));
        }
        if (s1 == __atomic_load_n(&h->seq[slot_idx], __ATOMIC_RELAXED)) return 1;
    }
    return 0;  /* too much contention to get a clean read */
}

/* Read the nth most recent value (0=latest, 1=previous, ...).
 * Returns 1 on success, 0 if n >= available entries or slot is unstable. */
static inline int ring_read_latest(RingHandle *h, uint64_t n, void *out) {
    uint64_t head = __atomic_load_n(&h->hdr->head, __ATOMIC_ACQUIRE);
    if (head == 0) return 0;
    uint64_t avail = head < h->capacity ? head : h->capacity;
    if (n >= avail) return 0;
    return ring_read_seq(h, head - 1 - n, out);
}

/* ================================================================
 * Status
 * ================================================================ */

static inline uint64_t ring_head(RingHandle *h) {
    return __atomic_load_n(&h->hdr->head, __ATOMIC_ACQUIRE);
}

static inline uint64_t ring_size(RingHandle *h) {
    uint64_t head = __atomic_load_n(&h->hdr->head, __ATOMIC_ACQUIRE);
    return head < h->capacity ? head : h->capacity;
}

/* ================================================================
 * Wait -- block until new data arrives
 * ================================================================ */

static inline void ring_make_deadline(double t, struct timespec *dl) {
    clock_gettime(CLOCK_MONOTONIC, dl);
    if (!(t < 1e9)) t = 1e9; /* clamp Inf/NaN/huge: avoid UB (time_t) cast -> instant spurious timeout */
    dl->tv_sec += (time_t)t;
    dl->tv_nsec += (long)((t - (double)(time_t)t) * 1e9);
    if (dl->tv_nsec >= 1000000000L) { dl->tv_sec++; dl->tv_nsec -= 1000000000L; }
}

static inline int ring_remaining(const struct timespec *dl, struct timespec *rem) {
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    rem->tv_sec = dl->tv_sec - now.tv_sec;
    rem->tv_nsec = dl->tv_nsec - now.tv_nsec;
    if (rem->tv_nsec < 0) { rem->tv_sec--; rem->tv_nsec += 1000000000L; }
    return rem->tv_sec >= 0;
}

/* Returns -1 on syscall errors, with waiters balanced before handling signals. */
static inline int ring_wait_until(RingHandle *h, uint64_t expected_count, const struct timespec *dl) {
    if (__atomic_load_n(&h->hdr->count, __ATOMIC_ACQUIRE) != expected_count) return 1;
    const struct timespec recheck = {RING_WAIT_RECHECK_SEC, 0};
    struct timespec rem;

    for (;;) {
        /* Register before checking count, in the writer's seq-cst order. */
        __atomic_add_fetch(&h->hdr->waiters, 1, __ATOMIC_SEQ_CST);
        uint32_t seq = __atomic_load_n(&h->hdr->wake_seq, __ATOMIC_ACQUIRE);
        uint64_t cur = __atomic_load_n(&h->hdr->count, __ATOMIC_SEQ_CST);
        int error = 0;
        if (cur == expected_count) {
            const struct timespec *pts = &recheck;
            if (dl) {
                if (!ring_remaining(dl, &rem)) {
                    __atomic_sub_fetch(&h->hdr->waiters, 1, __ATOMIC_RELAXED);
                    return __atomic_load_n(&h->hdr->count, __ATOMIC_ACQUIRE) != expected_count;
                }
                if (rem.tv_sec < RING_WAIT_RECHECK_SEC) pts = &rem;
            }
            if (syscall(SYS_futex, &h->hdr->wake_seq, FUTEX_WAIT, seq, pts, NULL, 0) < 0)
                error = errno;
        }
        __atomic_sub_fetch(&h->hdr->waiters, 1, __ATOMIC_RELAXED);
        if (error && error != EAGAIN && error != ETIMEDOUT) { errno = error; return -1; }
        if (__atomic_load_n(&h->hdr->count, __ATOMIC_ACQUIRE) != expected_count) return 1;
        if (dl && !ring_remaining(dl, &rem)) return 0;
        /* A signal caught just before FUTEX_WAIT interrupts nothing; let the caller dispatch it. */
        if (error == ETIMEDOUT) { errno = EINTR; return -1; }
    }
}

static inline int ring_wait(RingHandle *h, uint64_t expected_count, double timeout) {
    if (__atomic_load_n(&h->hdr->count, __ATOMIC_ACQUIRE) != expected_count) return 1;
    if (timeout == 0) return 0;
    struct timespec dl;
    if (timeout > 0) ring_make_deadline(timeout, &dl);
    return ring_wait_until(h, expected_count, timeout > 0 ? &dl : NULL);
}

/* ================================================================
 * Create / Open / Close
 * ================================================================ */

#define RING_ERR(fmt, ...) do { if (errbuf) snprintf(errbuf, RING_ERR_BUFLEN, fmt, ##__VA_ARGS__); } while(0)

typedef struct {
    uint64_t capacity, data_off, writers_off, total, stride;
    uint32_t elem_size;
} RingGeometry;

static inline uint64_t ring_seq_off(void) { return sizeof(RingHeader); }

static int ring_geometry(uint64_t capacity, uint32_t elem_size, uint32_t variant_id,
                         RingGeometry *g, char *errbuf) {
    if (!capacity) { RING_ERR("capacity must be > 0"); return 0; }
    if (!elem_size) { RING_ERR("elem_size must be > 0"); return 0; }
    bool rec = variant_id == RING_VAR_REC;
    uint64_t stride = rec ? ((uint64_t)elem_size + 7) & ~(uint64_t)7 : elem_size;
    uint64_t slot_bytes = sizeof(uint64_t) + stride + (rec ? sizeof(RingWriter) : 0);
    uint64_t limit = SIZE_MAX < INT64_MAX ? SIZE_MAX : INT64_MAX;
    if (capacity > (limit - sizeof(RingHeader)) / slot_bytes) {
        RING_ERR("capacity * elem_size overflow"); return 0;
    }
    g->capacity = capacity;
    g->elem_size = elem_size;
    g->stride = stride;
    g->data_off = sizeof(RingHeader) + capacity * sizeof(uint64_t);
    g->writers_off = g->data_off + capacity * stride;
    g->total = sizeof(RingHeader) + capacity * slot_bytes;
    return 1;
}

static void ring_init_header(void *base, const RingGeometry *g, uint32_t variant_id) {
    RingHeader *hdr = (RingHeader *)base;
    memset(base, 0, (size_t)g->total);
    hdr->version    = RING_VERSION;
    hdr->elem_size  = g->elem_size;
    hdr->variant_id = variant_id;
    hdr->capacity   = g->capacity;
    hdr->total_size = g->total;
    hdr->seq_off    = ring_seq_off();
    hdr->data_off   = g->data_off;
    __atomic_thread_fence(__ATOMIC_SEQ_CST);
    /* Publish magic LAST, as a release store: it is the commit point, so a
       creator killed before it leaves magic==0 and never a file mistaken for
       a valid one.  A kill during the field stores leaves one to remove by
       hand. */
    __atomic_store_n(&hdr->magic, RING_MAGIC, __ATOMIC_RELEASE);
}

/* Fixed element size for each supported variant; zero for unknown variants. */
static inline uint32_t ring_variant_elem_size(uint32_t variant_id) {
    switch (variant_id) {
        case RING_VAR_INT: return (uint32_t)sizeof(int64_t);
        case RING_VAR_F64: return (uint32_t)sizeof(double);
        default:           return 0;
    }
}

/* Validate a mapped header (shared by ring_create reopen and ring_open_fd). */
static inline int ring_validate_header(const RingHeader *hdr, uint64_t file_size,
                                        uint32_t expected_variant, RingGeometry *g) {
    if (__atomic_load_n(&hdr->magic, __ATOMIC_ACQUIRE) != RING_MAGIC) return 0;
    if (hdr->version != RING_VERSION) return 0;
    if (hdr->variant_id != expected_variant) return 0;
    uint32_t elem_size = __atomic_load_n(&hdr->elem_size, __ATOMIC_RELAXED);
    uint64_t capacity = __atomic_load_n(&hdr->capacity, __ATOMIC_RELAXED);
    if (expected_variant != RING_VAR_REC && elem_size != ring_variant_elem_size(expected_variant)) return 0;
    RingGeometry stored;
    if (!ring_geometry(capacity, elem_size, expected_variant, &stored, NULL)) return 0;
    if (stored.total != file_size || hdr->total_size != file_size ||
        hdr->seq_off != ring_seq_off() || hdr->data_off != stored.data_off) return 0;
    *g = stored;
    return 1;
}

static inline RingHandle *ring_setup(void *base, const RingGeometry *g, uint32_t variant_id,
                                    const char *path, int bfd, bool readonly) {
    size_t ms = (size_t)g->total;
    RingHandle *h = (RingHandle *)calloc(1, sizeof(RingHandle));
    if (!h) { munmap(base, ms); if (bfd >= 0) close(bfd); return NULL; }
    h->hdr = (RingHeader *)base;
    h->seq = (uint64_t *)((uint8_t *)base + ring_seq_off());
    h->data = (uint8_t *)base + g->data_off;
    if (variant_id == RING_VAR_REC) h->writers = (RingWriter *)((uint8_t *)base + g->writers_off);
    h->mmap_size = ms;
    h->elem_size = g->elem_size;
    h->capacity = g->capacity;
    h->stride = (size_t)g->stride;
    h->variant_id = variant_id;
    h->readonly = readonly;
    h->path = path ? strdup(path) : NULL;
    if (path && !h->path) {
        munmap(base, ms); if (bfd >= 0) close(bfd); free(h); return NULL;
    }
    h->notify_fd = -1;
    h->backing_fd = bfd;
    return h;
}

/* Securely obtain a fd for a file-backed segment: create it exclusively
 * (O_CREAT|O_EXCL|O_NOFOLLOW at `mode`, default 0600 = owner-only), or, if it
 * already exists, attach to it (O_RDWR|O_NOFOLLOW, no O_CREAT). O_EXCL blocks a
 * pre-seeded or hard-linked file and O_NOFOLLOW a symlink swap, so a local
 * attacker can no longer redirect or poison the backing store through the path.
 * Cross-user sharing is opt-in via a wider `mode` (e.g. 0660); the caller still
 * validates the file's contents. */
static int ring_secure_open(const char *path, mode_t mode, char *errbuf) {
    for (int attempt = 0; attempt < 100; attempt++) {
        int fd = open(path, O_RDWR|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC, mode);
        if (fd >= 0) return fd;
        if (errno != EEXIST) { RING_ERR("create %s: %s", path, strerror(errno)); return -1; }
        fd = open(path, O_RDWR|O_NOFOLLOW|O_CLOEXEC);
        if (fd >= 0) return fd;
        if (errno == ENOENT) continue;   /* creator unlinked between our two opens; retry */
        RING_ERR("open %s: %s", path, strerror(errno));  /* ELOOP => symlink rejected */
        return -1;
    }
    RING_ERR("open %s: create/attach kept racing", path);
    return -1;
}

/* True iff the whole file is zero -- what an abandoned mid-init
   creator leaves.  Lets recovery re-init only a provably-empty file, never
   one that merely starts with a zero word.  Cold path, so a byte scan is
   fine.  Read, not mapped: a read fault on a tmpfs hole allocates the page. */
static int ring_file_is_zero(int fd, uint64_t size) {
    char buf[16384];
    for (uint64_t off = 0; off < size; ) {
        ssize_t n = pread(fd, buf, size - off < sizeof buf ? (size_t)(size - off) : sizeof buf, (off_t)off);
        if (n <= 0) return 0;
        for (ssize_t i = 0; i < n; i++) if (buf[i]) return 0;
        off += (uint64_t)n;
    }
    return 1;
}

/* A sparse segment would SIGBUS at the first write the filesystem cannot back. */
static int ring_reserve(int fd, uint64_t size) {
    const char *sp = getenv("DATA_RINGBUFFER_SHARED_SPARSE");
    if (sp && *sp && strcmp(sp, "0")) return 0;
    /* Before Linux 6.11 tmpfs gives up at any pending signal and undoes the allocation, so a
     * periodic one could keep it from ever completing; SIGSTOP cannot be blocked. */
    sigset_t all, old;
    sigfillset(&all);
    sigprocmask(SIG_BLOCK, &all, &old);
    int e;
    do e = posix_fallocate(fd, 0, (off_t)size); while (e == EINTR);
    sigprocmask(SIG_SETMASK, &old, NULL);
    if (e == 0 || e == EOPNOTSUPP || e == EINVAL) return 0;
    errno = e;
    return -1;
}

static RingHandle *ring_create(const char *path, uint64_t capacity,
                                uint32_t elem_size, uint32_t variant_id,
                                mode_t mode, char *errbuf) {
    if (errbuf) errbuf[0] = '\0';
    RingGeometry g;
    if (!ring_geometry(capacity, elem_size, variant_id, &g, errbuf)) return NULL;
    uint64_t total = g.total;
    int anonymous = (path == NULL);
    int fd = -1;
    size_t map_size;
    void *base;

    if (anonymous) {
        map_size = (size_t)total;
        base = mmap(NULL, map_size, PROT_READ|PROT_WRITE, MAP_SHARED|MAP_ANONYMOUS, -1, 0);
        if (base == MAP_FAILED) { RING_ERR("mmap: %s", strerror(errno)); return NULL; }
    } else {
        fd = ring_secure_open(path, mode, errbuf);
        if (fd < 0) return NULL;
        if (flock(fd, LOCK_EX) < 0) { RING_ERR("flock: %s", strerror(errno)); close(fd); return NULL; }
        struct stat st;
        if (fstat(fd, &st) < 0) { RING_ERR("fstat: %s", strerror(errno)); flock(fd, LOCK_UN); close(fd); return NULL; }
        if ((uint64_t)st.st_size > SIZE_MAX) {
            RING_ERR("%s: file too large to map", path);
            flock(fd, LOCK_UN); close(fd); return NULL;
        }
        int is_new = (st.st_size == 0);
        if (!is_new && (uint64_t)st.st_size < sizeof(RingHeader)) {
            RING_ERR("%s: file too small (%lld)", path, (long long)st.st_size);
            flock(fd, LOCK_UN); close(fd); return NULL;
        }
        if (!is_new && st.st_blocks == 0) {
            uint32_t magic = UINT32_MAX;
            if (pread(fd, &magic, sizeof magic, 0) != (ssize_t)sizeof magic || magic != RING_MAGIC) {
                int recoverable = magic == 0 && (uint64_t)st.st_size == total && st.st_uid == geteuid();
                if (recoverable && ring_file_is_zero(fd, total)) {
                    is_new = 1;
                } else {
                    if (recoverable)
                        RING_ERR("%s: incomplete ring file left by an interrupted create; remove it and retry", path);
                    else RING_ERR("invalid ring file");
                    flock(fd, LOCK_UN); close(fd); return NULL;
                }
            }
        }
        if (is_new && (st.st_uid != geteuid() || fchmod(fd, mode) < 0)) {
            RING_ERR("%s: refusing to initialize file not owned by us", path);
            flock(fd, LOCK_UN); close(fd); return NULL;
        }
        if (is_new && ftruncate(fd, (off_t)total) < 0) {
            RING_ERR("ftruncate: %s", strerror(errno)); flock(fd, LOCK_UN); close(fd); return NULL;
        }
        if (is_new && ring_reserve(fd, total) < 0) {
            RING_ERR("%s: cannot reserve %llu bytes: %s", path, (unsigned long long)total, strerror(errno));
            if (ftruncate(fd, 0) < 0) { /* best effort */ }
            flock(fd, LOCK_UN); close(fd); return NULL;
        }
        map_size = is_new ? (size_t)total : (size_t)st.st_size;
        base = mmap(NULL, map_size, PROT_READ|PROT_WRITE, MAP_SHARED, fd, 0);
        if (base == MAP_FAILED) {
            RING_ERR("mmap: %s", strerror(errno));
            if (is_new && ftruncate(fd, 0) < 0) { /* best effort */ }
            flock(fd, LOCK_UN); close(fd); return NULL;
        }
        if (!is_new) {
            if (!ring_validate_header((RingHeader *)base, (uint64_t)st.st_size, variant_id, &g)) {
                /* Recover an abandoned mid-init file: a creator killed
                 * between the ftruncate and the header init leaves a
                 * full-size, all-zero (magic==0) file that would brick every
                 * future open of this path.  Re-initialize ONLY when it is
                 * exactly our size, still uninitialized, and owned by us;
                 * anything else still errors. */
                if (((RingHeader *)base)->magic == 0 && (uint64_t)st.st_size == total
                    && st.st_uid == geteuid() && ring_file_is_zero(fd, map_size)) {
                    if (fchmod(fd, mode) < 0) {
                        RING_ERR("%s: fchmod: %s", path, strerror(errno));
                        munmap(base, map_size); flock(fd, LOCK_UN); close(fd); return NULL;
                    }
                    if (ring_reserve(fd, total) < 0) {
                        RING_ERR("%s: cannot reserve %llu bytes: %s", path, (unsigned long long)total, strerror(errno));
                        munmap(base, map_size); flock(fd, LOCK_UN); close(fd); return NULL;
                    }
                    goto initialize;
                }
                if (((RingHeader *)base)->magic == 0 && (uint64_t)st.st_size == total
                    && st.st_uid == geteuid()) {
                    RING_ERR("%s: incomplete ring file left by an interrupted create; remove it and retry", path);
                    munmap(base, map_size); flock(fd, LOCK_UN); close(fd); return NULL;
                }
                RING_ERR("invalid ring file"); munmap(base, map_size); flock(fd, LOCK_UN); close(fd); return NULL;
            }
            flock(fd, LOCK_UN); close(fd);
            if (variant_id == RING_VAR_REC && g.elem_size != elem_size) {
                RING_ERR("record_size does not match existing ring");
                munmap(base, map_size);
                return NULL;
            }
            return ring_setup(base, &g, variant_id, path, -1, false);
        }
    }
initialize:
    ring_init_header(base, &g, variant_id);
    if (fd >= 0) { flock(fd, LOCK_UN); close(fd); }
    return ring_setup(base, &g, variant_id, path, -1, false);
}

static RingHandle *ring_create_memfd(const char *name, uint64_t capacity,
                                      uint32_t elem_size, uint32_t variant_id,
                                      char *errbuf) {
    if (errbuf) errbuf[0] = '\0';
    RingGeometry g;
    if (!ring_geometry(capacity, elem_size, variant_id, &g, errbuf)) return NULL;
    uint64_t total = g.total;
    int fd = memfd_create(name ? name : "ring", MFD_CLOEXEC | MFD_ALLOW_SEALING);
    if (fd < 0) { RING_ERR("memfd_create: %s", strerror(errno)); return NULL; }
    if (ftruncate(fd, (off_t)total) < 0) { RING_ERR("ftruncate: %s", strerror(errno)); close(fd); return NULL; }
    if (ring_reserve(fd, total) < 0) {
        RING_ERR("memfd: cannot reserve %llu bytes: %s", (unsigned long long)total, strerror(errno));
        close(fd); return NULL;
    }
    (void)fcntl(fd, F_ADD_SEALS, F_SEAL_SHRINK | F_SEAL_GROW);
    void *base = mmap(NULL, (size_t)total, PROT_READ|PROT_WRITE, MAP_SHARED, fd, 0);
    if (base == MAP_FAILED) { RING_ERR("mmap: %s", strerror(errno)); close(fd); return NULL; }
    ring_init_header(base, &g, variant_id);
    return ring_setup(base, &g, variant_id, NULL, fd, false);
}

static RingHandle *ring_attach_fd(int fd, uint32_t variant_id, const char *readonly_path, char *errbuf) {
    if (errbuf) errbuf[0] = '\0';
    struct stat st;
    if (fstat(fd, &st) < 0) { RING_ERR("fstat: %s", strerror(errno)); return NULL; }
    if ((uint64_t)st.st_size > SIZE_MAX) { RING_ERR("file too large to map"); return NULL; }
    if ((uint64_t)st.st_size < sizeof(RingHeader)) { RING_ERR("too small"); return NULL; }
    /* before mmap: a creator may truncate the file until it has set magic */
    uint32_t magic;
    if (pread(fd, &magic, sizeof magic, offsetof(RingHeader, magic)) != (ssize_t)sizeof magic || magic != RING_MAGIC) {
        RING_ERR("invalid ring"); return NULL;
    }
    size_t ms = (size_t)st.st_size;
    void *base = mmap(NULL, ms, readonly_path ? PROT_READ : PROT_READ|PROT_WRITE, MAP_SHARED, fd, 0);
    if (base == MAP_FAILED) { RING_ERR("mmap: %s", strerror(errno)); return NULL; }
    RingGeometry g;
    if (!ring_validate_header((RingHeader *)base, (uint64_t)st.st_size, variant_id, &g)) {
        RING_ERR("invalid ring"); munmap(base, ms); return NULL;
    }
    if (readonly_path) return ring_setup(base, &g, variant_id, readonly_path, -1, true);
    int myfd = fcntl(fd, F_DUPFD_CLOEXEC, 0);
    if (myfd < 0) { RING_ERR("fcntl: %s", strerror(errno)); munmap(base, ms); return NULL; }
    return ring_setup(base, &g, variant_id, NULL, myfd, false);
}

static RingHandle *ring_open_fd(int fd, uint32_t variant_id, char *errbuf) {
    return ring_attach_fd(fd, variant_id, NULL, errbuf);
}

static RingHandle *ring_open_readonly(const char *path, uint32_t variant_id, char *errbuf) {
    int fd = open(path, O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK);
    if (fd < 0) { RING_ERR("open %s: %s", path, strerror(errno)); return NULL; }
    RingHandle *h = ring_attach_fd(fd, variant_id, path, errbuf);
    close(fd);
    return h;
}

static void ring_destroy(RingHandle *h) {
    if (!h) return;
    if (h->notify_fd >= 0) close(h->notify_fd);
    if (h->backing_fd >= 0) close(h->backing_fd);
    if (h->hdr) munmap(h->hdr, h->mmap_size);
    free(h->path);
    free(h);
}

/* NOT concurrency-safe -- caller must ensure no concurrent writers/readers. */
static void ring_clear(RingHandle *h) {
    uint64_t cap = h->capacity;
    /* Reset per-slot seq: otherwise new writes at pos=0 look stale against
     * old high seq marks. */
    for (uint64_t i = 0; i < cap; i++) {
        __atomic_store_n(&h->seq[i], 0, __ATOMIC_RELAXED);
        if (h->writers) {
            __atomic_store_n(&h->writers[i].state, 0, __ATOMIC_RELAXED);
            __atomic_store_n(&h->writers[i].pid, 0, __ATOMIC_RELAXED);
        }
    }
    __atomic_store_n(&h->hdr->head, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&h->hdr->count, 0, __ATOMIC_RELEASE);
    __atomic_add_fetch(&h->hdr->wake_seq, 1, __ATOMIC_RELEASE);
    /* Wake any ring_wait callers parked with timeout=-1 so they re-check.
     * StoreLoad barrier: see the wake in the write path. */
    __atomic_thread_fence(__ATOMIC_SEQ_CST);
    if (__atomic_load_n(&h->hdr->waiters, __ATOMIC_RELAXED) > 0)
        syscall(SYS_futex, &h->hdr->wake_seq, FUTEX_WAKE, INT_MAX, NULL, NULL, 0);
}

static int ring_create_eventfd(RingHandle *h) {
    if (h->notify_fd >= 0) return h->notify_fd;
    int efd = eventfd(0, EFD_NONBLOCK|EFD_CLOEXEC);
    if (efd < 0) return -1;
    h->notify_fd = efd; return efd;
}
static int ring_notify(RingHandle *h) {
    if (h->notify_fd < 0) return 0;
    uint64_t v = 1; return write(h->notify_fd, &v, sizeof(v)) == sizeof(v);
}
static int64_t ring_eventfd_consume(RingHandle *h) {
    if (h->notify_fd < 0) return -1;
    uint64_t v = 0;
    if (read(h->notify_fd, &v, sizeof(v)) != sizeof(v)) return -1;
    return (int64_t)v;
}
static int ring_msync(RingHandle *h) { return msync(h->hdr, h->mmap_size, MS_SYNC); }

#endif /* RING_H */
