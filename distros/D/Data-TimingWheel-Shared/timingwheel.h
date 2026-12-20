/*
 * timingwheel.h -- Shared-memory hashed timing wheel for Linux
 *
 * O(1) timer scheduling: a single-level hashed timing wheel of num_slots buckets
 * over a fixed pool of timers.  Scheduling a timer to fire in `delay` ticks and
 * cancelling a timer are O(1); advancing the wheel one tick fires the timers due
 * in the current bucket.  Timers whose delay exceeds one full rotation carry a
 * "rounds" counter decremented once per rotation.  The wheel lives in a shared
 * mapping so several processes schedule into and advance one clock; a
 * write-preferring futex rwlock with reader-slot dead-process recovery guards
 * mutation.  Each timer carries an arbitrary 64-bit payload returned when it
 * fires.
 *
 * Layout: Header -> reader_slots[1024] -> occ bitmap -> slots[num_slots] -> timers[capacity]
 */

#ifndef TW_H
#define TW_H

#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <time.h>
#include <limits.h>
#include <signal.h>
#include <stdio.h>
#include <math.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <sys/eventfd.h>
#include <sys/syscall.h>
#include <linux/futex.h>
#include <pthread.h>

#if defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__
#error "timingwheel.h: requires little-endian architecture"
#endif


/* ================================================================
 * Constants
 * ================================================================ */

#define TW_MAGIC        0x4C485754  /* TimingWheel */
#define TW_VERSION      2   /* 2: added the occupancy bitmap region (layout change) */
#define TW_ERR_BUFLEN   (PATH_MAX + 256)
#ifndef TW_READER_SLOTS
#define TW_READER_SLOTS 1024         /* max concurrent reader processes for dead-process recovery */
#endif
/* Occupancy bitmap: one bit per reader slot, set when a process claims a slot and
 * cleared on clean release.  A writer scans these TW_OCC_WORDS words to visit
 * only OCCUPIED slots (O(words + live readers)) instead of all TW_READER_SLOTS. */
#define TW_OCC_WORDS    (((TW_READER_SLOTS) + 63) / 64)   /* 16 for 1024 slots */
#define TW_OCC_BYTES    ((uint64_t)TW_OCC_WORDS * 8)       /* 128 bytes */
#define TW_MIN_SLOTS    1
#define TW_MAX_SLOTS    0x1000000U    /* 2^24 wheel slots */
#define TW_MIN_CAP      1
#define TW_MAX_CAP      0x1000000U    /* 2^24 concurrent timers (index fits uint32, < TW_NIL) */
#define TW_NIL          0xFFFFFFFFU   /* empty list link / free-list terminator */
#define TW_OP_CLEAR     1u            /* hdr->op: a clear is in progress */
#define TW_OP_ADVANCE_ROUNDS 2u
#define TW_OP_ADVANCE_CLOCK  3u
#define TW_ROUNDS_ADJUSTED (UINT64_C(1) << 63)
#define TW_ADVANCE_SHORT 32

#define TW_ERR(fmt, ...) do { if (errbuf) snprintf(errbuf, TW_ERR_BUFLEN, fmt, ##__VA_ARGS__); } while (0)

/* ================================================================
 * Structs
 * ================================================================ */

/* Per-process slot for dead-process recovery.  In the reader-slots-only rwlock a
 * reader's ENTIRE contribution to the shared lock is `rdepth` in its OWN slot --
 * there is no separate shared reader counter to fall out of sync with it -- so a
 * dead reader's contribution is exactly this one word, which a draining writer
 * neutralises by clearing the slot's pid (the scan then ignores the slot).  No
 * orphaned counter can exist, so there is no quiescent force-reset and sustained
 * readers cannot starve a writer.  _rsv1/_rsv2 are kept only to preserve the
 * 16-byte slot size across the already-released builds. */
typedef struct {
    uint32_t pid;      /* 0 = unclaimed */
    uint32_t rdepth;   /* read-locks THIS process currently holds (recursion-safe) */
    uint32_t _rsv1;    /* reserved (was waiters_parked); unused, kept for layout size */
    uint32_t _rsv2;    /* reserved (was writers_parked); unused, kept for layout size */
} TwReaderSlot;

struct TwHeader {
    uint32_t magic, version;          /* 0,4 */
    uint32_t num_slots;               /* 8   wheel resolution (buckets) */
    uint32_t capacity;                /* 12  max concurrent timers */
    uint64_t now;                     /* 16  absolute tick counter */
    uint32_t cur;                     /* 24  current wheel position (now % num_slots) */
    uint32_t free_head;               /* 28  free-list head (timer index) or TW_NIL */
    uint64_t count;                   /* 32  active timers */
    uint64_t slots_off;               /* 40  offset of the slot heads (num_slots uint32) */
    uint64_t timers_off;              /* 48  offset of the timer pool */
    uint64_t total_size;              /* 56 */
    uint64_t reader_slots_off;        /* 64 */
    uint32_t wlock;                   /* 72  WRITER word ONLY: 0 (free) or WRITER_BIT|pid.  NOT a reader count. */
    uint32_t rwait;                   /* 76  parked-waiter hint (readers+writers blocked on wlock); over-count-safe */
    uint32_t drain_seq;               /* 80  futex bumped by a reader releasing under a draining writer (wakes it) */
    uint32_t slotless_rdepth;         /* readers holding with no reader-slot (documented residual) */
    uint64_t stat_ops;                /* 88 */
    uint32_t op;                      /* 96  TW_OP_* in progress, 0 = none (was padding) */
    uint32_t _pad1;
    uint64_t next_due;
    uint64_t next_due_ops;             /* a different stat_ops invalidates the cached deadline */
    uint64_t advance_tick;
    uint8_t  _pad[128];
};
typedef struct TwHeader TwHeader;

_Static_assert(sizeof(TwHeader) == 256, "TwHeader must be 256 bytes");

/* One timer: a payload plus the number of full wheel rotations remaining before
 * it fires, linked into its bucket by a doubly-linked list (prev/next) for O(1)
 * cancellation.  state is 0 when the timer sits on the free list, 1 when active. */
typedef struct {
    uint64_t payload;
    uint64_t rounds;
    uint32_t prev;
    uint32_t next;
    uint32_t slot;
    uint32_t state;
} TwTimer;
_Static_assert(sizeof(TwTimer) == 32, "TwTimer must be 32 bytes");

/* ---- Process-local handle ---- */

typedef struct TwHandle {
    TwHeader     *hdr;
    TwReaderSlot *reader_slots;  /* TW_READER_SLOTS entries */
    uint64_t     *occ;           /* TW_OCC_WORDS-word slot-occupancy bitmap (trusted layout offset) */
    void         *base;          /* mmap base */
    uint64_t      slots_off;     /* validated offsets, cached: never re-read from the peer-writable header */
    uint64_t      timers_off;
    uint32_t      num_slots;     /* cached */
    uint32_t      capacity;      /* cached */
    size_t        mmap_size;
    char         *path;          /* backing file path (strdup'd) */
    int           backing_fd;    /* memfd or reopened-fd to close on destroy, -1 for file/anon */
    int           notify_fd;
    uint32_t      my_slot_idx;   /* UINT32_MAX if all slots taken (no recovery for this handle) */
    uint32_t      cached_pid;    /* getpid() cached at last slot claim */
    uint32_t      cached_fork_gen; /* tw_fork_gen value at last slot claim */
    uint32_t slotless_held; /* read-locks this process holds with no reader-slot */
    char         *unlink_path;   /* absolute path for a relative backing path */
} TwHandle;

/* ================================================================
 * Futex-based write-preferring read-write lock (reader-slots-only)
 * with dead-process recovery
 *
 * The reader count is NOT stored in a shared counter.  It is DISTRIBUTED across
 * per-process reader slots: each slot's `rdepth` is that process's entire
 * contribution to the lock.  A reader publishes its presence in its own slot and
 * then re-checks the writer word; a writer publishes the writer word and then
 * scans every slot until all live readers' rdepth reach 0.  Sequentially-
 * consistent store+load on each side (a Dekker handshake) gives mutual exclusion.
 *
 * Because a reader's whole contribution is ONE atomic word owned by ONE process,
 * a crashed reader is recovered by clearing that one slot (CAS its pid to 0) --
 * there is no second counter to strand, no orphaned +1, and therefore no
 * quiescent force-reset.  A reader killed anywhere in rdlock/rdunlock leaves at
 * most `rdepth>0` in its dead slot, which the draining writer clears directly, so
 * sustained read traffic can never starve a writer.  Write-preference is inherent
 * in the gate (new readers see wlock!=0 and yield), so there is no reader-count
 * yield hack.
 * ================================================================ */

#define TW_RWLOCK_SPIN_LIMIT 32
#define TW_LOCK_TIMEOUT_SEC  2  /* FUTEX_WAIT timeout for stale-lock detection / drain re-scan */

static inline void tw_rwlock_spin_pause(void) {
#if defined(__x86_64__) || defined(__i386__)
    __asm__ volatile("pause" ::: "memory");
#elif defined(__aarch64__)
    __asm__ volatile("yield" ::: "memory");
#else
    __asm__ volatile("" ::: "memory");
#endif
}

/* Writer word encoding: WRITER_BIT|pid when write-locked, 0 when free. */
#define TW_RWLOCK_WRITER_BIT 0x80000000U
#define TW_RWLOCK_PID_MASK   0x7FFFFFFFU
#define TW_RWLOCK_WR(pid)    (TW_RWLOCK_WRITER_BIT | ((uint32_t)(pid) & TW_RWLOCK_PID_MASK))

/* A zombie (dead but not yet reaped) still answers kill(pid,0) as alive, so a
 * process that crashed while holding the lock and lingers unreaped would never
 * be recovered.  Treat /proc/<pid>/stat state 'Z' as dead.  Linux-only (as is
 * this module); if /proc is unreadable we fall back to "alive" (safe: we never
 * force-recover a possibly-live holder). */
static inline int tw_pid_is_zombie(uint32_t pid) {
    char path[32], buf[256];
    snprintf(path, sizeof(path), "/proc/%u/stat", (unsigned)pid);
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0) return 0;
    buf[n] = '\0';
    /* "pid (comm) state ..."; comm may contain ')', so scan to the last one. */
    char *rp = strrchr(buf, ')');
    if (!rp || rp + 2 >= buf + n) return 0;   /* need ") X" within the bytes read */
    return rp[1] == ' ' && rp[2] == 'Z';
}
/* 1 if alive or unknown, 0 if definitely dead.  Cannot detect PID reuse: a
 * recycled PID reports "alive" and the slot is not reclaimed until that
 * process exits.  See "Crash Safety" in the POD. */
static inline int tw_pid_alive(uint32_t pid) {
    if (pid == 0) return 0; /* no owner recorded, treat as dead */
    if (kill((pid_t)pid, 0) == -1 && errno == ESRCH) return 0; /* definitely dead */
    return !tw_pid_is_zombie(pid); /* kill() also succeeds for a zombie -> treat as dead */
}

static const struct timespec tw_lock_timeout = { TW_LOCK_TIMEOUT_SEC, 0 };

/* Process-global fork-generation counter.  Incremented in the pthread_atfork
 * child callback so every open handle detects a fork transition on the next
 * lock call without paying a getpid() syscall on the hot path. */
static uint32_t tw_fork_gen = 1;
static pthread_once_t tw_atfork_once = PTHREAD_ONCE_INIT;
static void tw_on_fork_child(void) {
    __atomic_add_fetch(&tw_fork_gen, 1, __ATOMIC_RELAXED);
}
static void tw_atfork_init(void) {
    pthread_atfork(NULL, NULL, tw_on_fork_child);
}

/* Occupancy bitmap: set a slot's bit when it is claimed, clear it on clean
 * release.  SEQ_CST so a set bit is ordered before the slot's rdepth can go
 * non-zero (bit set in claim, which precedes any rdlock), letting a writer's
 * SEQ_CST bitmap scan never miss a slot a committed reader holds. */
static inline void tw_occ_set(TwHandle *h, uint32_t s) {
    __atomic_fetch_or(&h->occ[s >> 6], (uint64_t)1 << (s & 63), __ATOMIC_SEQ_CST);
}
static inline void tw_occ_clear(TwHandle *h, uint32_t s) {
    __atomic_fetch_and(&h->occ[s >> 6], ~((uint64_t)1 << (s & 63)), __ATOMIC_SEQ_CST);
}

/* Ensure this process owns a reader slot.  Called from the lock helpers so
 * that fork()'d children pick up their own slot lazily instead of sharing
 * the parent's.  Hot-path is a single relaxed load + compare; only on a
 * fork-generation mismatch do we touch getpid() and scan slots. */
static inline void tw_claim_reader_slot(TwHandle *h) {
    uint32_t cur_gen = __atomic_load_n(&tw_fork_gen, __ATOMIC_RELAXED);
    if (__builtin_expect(cur_gen == h->cached_fork_gen && h->my_slot_idx != UINT32_MAX, 1))
        return;
    /* Cold path -- register the atfork hook once per process, then claim. */
    pthread_once(&tw_atfork_once, tw_atfork_init);
    /* Re-read after pthread_once: tw_on_fork_child may have bumped it. */
    cur_gen = __atomic_load_n(&tw_fork_gen, __ATOMIC_RELAXED);
    uint32_t now_pid = (uint32_t)getpid();
    h->cached_pid = now_pid;
    if (cur_gen != h->cached_fork_gen) h->slotless_held = 0;  /* fork: child holds none of the parent's slotless read locks */
    h->cached_fork_gen = cur_gen;
    h->my_slot_idx = UINT32_MAX;
    uint32_t start = now_pid % TW_READER_SLOTS;
    /* Pass 1: take a free slot. */
    for (uint32_t i = 0; i < TW_READER_SLOTS; i++) {
        uint32_t s = (start + i) % TW_READER_SLOTS;
        uint32_t expected = 0;
        if (__atomic_compare_exchange_n(&h->reader_slots[s].pid,
                &expected, now_pid, 0,
                __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) {
            /* Fresh owner holds no read locks yet; clear any stale rdepth left by
             * a dead predecessor (its contribution is dropped as we take over). */
            __atomic_store_n(&h->reader_slots[s].rdepth, 0, __ATOMIC_RELAXED);
            tw_occ_set(h, s);   /* mark occupied BEFORE any rdlock can bump rdepth */
            h->my_slot_idx = s;
            return;
        }
    }
    /* Pass 2: no free slot -- reclaim one whose owner is dead.  Safe to take even
     * if its rdepth>0: clearing pid drops the dead reader's entire contribution
     * (a writer scan ignores rdepth when pid==0) and we reset rdepth to 0 as we
     * claim it. */
    for (uint32_t i = 0; i < TW_READER_SLOTS; i++) {
        uint32_t dpid = __atomic_load_n(&h->reader_slots[i].pid, __ATOMIC_ACQUIRE);
        if (dpid == 0 || dpid == now_pid || tw_pid_alive(dpid)) continue;
        uint32_t expected = dpid;
        if (__atomic_compare_exchange_n(&h->reader_slots[i].pid, &expected, now_pid, 0,
                __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) {
            __atomic_store_n(&h->reader_slots[i].rdepth, 0, __ATOMIC_RELAXED);
            tw_occ_set(h, i);
            h->my_slot_idx = i;
            return;
        }
    }
    /* Table full -- leave my_slot_idx = UINT32_MAX so this handle takes the
     * slotless path (lock still works; recovery of THIS reader's death is the
     * documented slotless limitation). */
}

/* Wait until no live reader holds the lock; the caller owns wlock, so no NEW
 * reader can join (they see wlock!=0 and yield).  The SEQ_CST wlock CAS + the
 * SEQ_CST rdepth loads below are the writer side of the Dekker handshake. */
static inline void tw_rwlock_drain(TwHandle *h) {
    TwHeader *hdr = h->hdr;
    for (;;) {
        uint32_t v = __atomic_load_n(&hdr->drain_seq, __ATOMIC_ACQUIRE);  /* snapshot BEFORE scan */
        int busy = 0;
        /* Visit only OCCUPIED slots via the occupancy bitmap (SEQ_CST: a committed
         * reader's bit -- set in claim, before its rdepth++ -- is ordered before
         * this scan, so no held slot is skipped).  O(TW_OCC_WORDS + live readers)
         * instead of O(TW_READER_SLOTS). */
        for (uint32_t w = 0; w < TW_OCC_WORDS; w++) {
            uint64_t word = __atomic_load_n(&h->occ[w], __ATOMIC_SEQ_CST);
            while (word) {
                uint32_t i = (w << 6) + (uint32_t)__builtin_ctzll(word);
                word &= word - 1;                          /* consume this bit (local copy) */
                uint32_t rd = __atomic_load_n(&h->reader_slots[i].rdepth, __ATOMIC_SEQ_CST);
                if (rd == 0) continue;                      /* occupied but not read-locking now */
                uint32_t pid = __atomic_load_n(&h->reader_slots[i].pid, __ATOMIC_ACQUIRE);
                if (pid == 0) continue;                     /* stale rdepth on a freed slot */
                if (!tw_pid_alive(pid)) {
                    /* Dead reader: drop its pid so the slot no longer counts.  Leave
                     * the occ bit set (harmless -- a later scan hits pid==0 and skips,
                     * a re-claim re-sets it) to avoid racing a concurrent claimant. */
                    uint32_t ep = pid;
                    __atomic_compare_exchange_n(&h->reader_slots[i].pid, &ep, 0,
                            0, __ATOMIC_ACQ_REL, __ATOMIC_RELAXED);
                    continue;
                }
                busy = 1;                                   /* live reader still holding */
            }
        }
        /* A live slotless reader keeps us waiting; a crashed slotless reader that
         * cannot be attributed to a pid is the documented slotless limitation. */
        if (__atomic_load_n(&hdr->slotless_rdepth, __ATOMIC_SEQ_CST) != 0)
            busy = 1;
        if (!busy)
            return;                                    /* exclusive: wlock held + every rdepth 0 */
        /* Wait for a reader to release (drain_seq bump) or time out to re-scan
         * (which reclaims any newly-dead slotted reader). */
        syscall(SYS_futex, &hdr->drain_seq, FUTEX_WAIT, v, &tw_lock_timeout, NULL, 0);
    }
}

/* 1 if this process holds a read lock on the segment (through any handle).  Such a
 * lock predates the current wlock holder, whose drain could then never have
 * finished: it died before mutating anything. */
static int tw_self_reading(TwHandle *h) {
    if (h->slotless_held) return 1;
    uint32_t me = (uint32_t)getpid();
    for (uint32_t i = 0; i < TW_READER_SLOTS; i++)
        if (__atomic_load_n(&h->reader_slots[i].pid, __ATOMIC_ACQUIRE) == me &&
            __atomic_load_n(&h->reader_slots[i].rdepth, __ATOMIC_ACQUIRE) != 0)
            return 1;
    return 0;
}

static void tw_repair_locked(TwHandle *h);

/* Force-recover a stale WRITE lock left by a dead writer (held or mid-drain).
 * CAS to OUR pid to hold the lock while repairing shared state, then release.
 * Using our pid (not a bare WRITER_BIT sentinel) means a subsequent recovering
 * process can detect and re-recover if we crash mid-recovery. */
static inline void tw_recover_stale_lock(TwHandle *h, uint32_t observed_wlock) {
    TwHeader *hdr = h->hdr;
    uint32_t mypid = TW_RWLOCK_WR((uint32_t)getpid());
    if (!__atomic_compare_exchange_n(&hdr->wlock, &observed_wlock,
            mypid, 0, __ATOMIC_SEQ_CST, __ATOMIC_RELAXED))
        return;
    if (!tw_self_reading(h)) {
        tw_rwlock_drain(h);
        tw_repair_locked(h);
    }
    __atomic_store_n(&hdr->wlock, 0, __ATOMIC_RELEASE);
    if (__atomic_load_n(&hdr->rwait, __ATOMIC_RELAXED) > 0)
        syscall(SYS_futex, &hdr->wlock, FUTEX_WAKE, INT_MAX, NULL, NULL, 0);
}

/* Inspect the writer word after a futex-wait timeout.  If a dead writer holds
 * it, force-recover.  Dead READERS need no action here: only a writer that owns
 * wlock drains readers, and it clears dead readers inline in its own scan. */
static inline void tw_recover_after_timeout(TwHandle *h) {
    uint32_t val = __atomic_load_n(&h->hdr->wlock, __ATOMIC_RELAXED);
    if (val >= TW_RWLOCK_WRITER_BIT) {
        uint32_t pid = val & TW_RWLOCK_PID_MASK;
        if (!tw_pid_alive(pid))
            tw_recover_stale_lock(h, val);
    }
}

/* Bump/drop the parked-waiter hint.  Both readers (blocked at the gate) and
 * writers (blocked acquiring wlock) wait on the wlock futex and use this, so
 * wrunlock/recover know whether a FUTEX_WAKE is worth a syscall.  A waiter
 * SIGKILLed while parked leaves rwait over-counted -> at most a spurious wake
 * (harmless); it can never under-count, so no wakeup is lost. */
static inline void tw_park(TwHandle *h) {
    __atomic_add_fetch(&h->hdr->rwait, 1, __ATOMIC_RELAXED);
}
static inline void tw_unpark(TwHandle *h) {
    __atomic_sub_fetch(&h->hdr->rwait, 1, __ATOMIC_RELAXED);
}

/* Publish (inc) / retract (dec) this reader's presence -- its ENTIRE
 * contribution to the lock.  A slotted reader uses its slot's rdepth; a reader
 * that could not claim a slot uses the global slotless_rdepth.  inc() is SEQ_CST
 * so the wlock re-check that follows it in rdlock forms a Dekker handshake with
 * the writer's SEQ_CST wlock-store + rdepth-scan.  leave() peels slotless first
 * so a slot claimed mid-hold cannot misattribute the decrement. */
static inline void tw_rdepth_inc(TwHandle *h) {
    if (h->my_slot_idx != UINT32_MAX) {
        __atomic_add_fetch(&h->reader_slots[h->my_slot_idx].rdepth, 1, __ATOMIC_SEQ_CST);
    } else {
        __atomic_add_fetch(&h->hdr->slotless_rdepth, 1, __ATOMIC_SEQ_CST);
        h->slotless_held++;
    }
}
static inline void tw_rdepth_dec(TwHandle *h) {
    if (h->slotless_held > 0) {
        h->slotless_held--;
        __atomic_sub_fetch(&h->hdr->slotless_rdepth, 1, __ATOMIC_RELEASE);
    } else if (h->my_slot_idx != UINT32_MAX) {
        __atomic_sub_fetch(&h->reader_slots[h->my_slot_idx].rdepth, 1, __ATOMIC_RELEASE);
    }
}

/* Wake a writer that may be draining readers (it waits on drain_seq).  Called
 * after every rdepth decrement so a released read lock lets the writer re-scan
 * promptly instead of waiting out its timeout. */
static inline void tw_reader_wake_drain(TwHandle *h) {
    if (__atomic_load_n(&h->hdr->wlock, __ATOMIC_ACQUIRE) != 0) {
        __atomic_add_fetch(&h->hdr->drain_seq, 1, __ATOMIC_RELEASE);
        syscall(SYS_futex, &h->hdr->drain_seq, FUTEX_WAKE, 1, NULL, NULL, 0);
    }
}

static inline void tw_rwlock_rdlock(TwHandle *h) {
    tw_claim_reader_slot(h);
    TwHeader *hdr = h->hdr;
    for (int spin = 0; ; spin++) {
        uint32_t cur = __atomic_load_n(&hdr->wlock, __ATOMIC_ACQUIRE);
        if (cur == 0) {
            /* Optimistically take the read: publish rdepth, then re-check wlock.
             * SEQ_CST inc + SEQ_CST load vs the writer's SEQ_CST wlock CAS +
             * SEQ_CST rdepth scan: by the single total order of SEQ_CST ops the
             * two sides cannot both miss each other, so we never hold
             * concurrently with a writer. */
            tw_rdepth_inc(h);
            if (__atomic_load_n(&hdr->wlock, __ATOMIC_SEQ_CST) == 0)
                return;                       /* no writer after our publish -> we hold the read lock */
            /* A writer appeared during our publish -- yield to it (write-preferring). */
            tw_rdepth_dec(h);
            tw_reader_wake_drain(h);          /* let the draining writer see rdepth drop */
            spin = 0;
            continue;
        }
        /* wlock != 0: a writer holds or is acquiring.  Recover if it is dead. */
        if (cur >= TW_RWLOCK_WRITER_BIT &&
            !tw_pid_alive(cur & TW_RWLOCK_PID_MASK)) {
            tw_recover_stale_lock(h, cur);
            spin = 0;
            continue;
        }
        if (__builtin_expect(spin < TW_RWLOCK_SPIN_LIMIT, 1)) {
            tw_rwlock_spin_pause();
            continue;
        }
        tw_park(h);
        cur = __atomic_load_n(&hdr->wlock, __ATOMIC_RELAXED);
        if (cur != 0) {
            long rc = syscall(SYS_futex, &hdr->wlock, FUTEX_WAIT, cur,
                              &tw_lock_timeout, NULL, 0);
            if (rc == -1 && errno == ETIMEDOUT) {
                tw_unpark(h);
                tw_recover_after_timeout(h);
                spin = 0;
                continue;
            }
        }
        tw_unpark(h);
        spin = 0;
    }
}

static inline void tw_rwlock_rdunlock(TwHandle *h) {
    tw_rdepth_dec(h);                 /* RELEASE: drop our entire contribution */
    tw_reader_wake_drain(h);          /* if a writer is draining, wake it to re-scan */
}

static inline void tw_rwlock_wrlock(TwHandle *h) {
    tw_claim_reader_slot(h);  /* refresh cached_pid across fork */
    TwHeader *hdr = h->hdr;
    /* Encode PID in the wlock word itself (0x80000000 | pid) to eliminate any
     * crash window between acquiring the lock and storing the owner. */
    uint32_t mypid = TW_RWLOCK_WR(h->cached_pid);
    /* Phase 1: acquire the writer word (mutual exclusion among writers). */
    for (int spin = 0; ; spin++) {
        uint32_t expected = 0;
        if (__atomic_compare_exchange_n(&hdr->wlock, &expected, mypid,
                0, __ATOMIC_SEQ_CST, __ATOMIC_RELAXED))
            break;
        /* Contended: expected now holds the current wlock value. */
        if (expected >= TW_RWLOCK_WRITER_BIT &&
            !tw_pid_alive(expected & TW_RWLOCK_PID_MASK)) {
            tw_recover_stale_lock(h, expected);
            spin = 0;
            continue;
        }
        if (__builtin_expect(spin < TW_RWLOCK_SPIN_LIMIT, 1)) {
            tw_rwlock_spin_pause();
            continue;
        }
        tw_park(h);
        uint32_t cur = __atomic_load_n(&hdr->wlock, __ATOMIC_RELAXED);
        if (cur != 0) {
            long rc = syscall(SYS_futex, &hdr->wlock, FUTEX_WAIT, cur,
                              &tw_lock_timeout, NULL, 0);
            if (rc == -1 && errno == ETIMEDOUT) {
                tw_unpark(h);
                tw_recover_after_timeout(h);
                spin = 0;
                continue;
            }
        }
        tw_unpark(h);
        spin = 0;
    }
    /* Phase 2: drain the readers that were already holding when we won the CAS. */
    tw_rwlock_drain(h);
}

static inline void tw_rwlock_wrunlock(TwHandle *h) {
    TwHeader *hdr = h->hdr;
    __atomic_store_n(&hdr->wlock, 0, __ATOMIC_RELEASE);
    if (__atomic_load_n(&hdr->rwait, __ATOMIC_RELAXED) > 0)
        syscall(SYS_futex, &hdr->wlock, FUTEX_WAKE, INT_MAX, NULL, NULL, 0);
}

/* ================================================================
 * Layout math + create / open / destroy
 *
 * Layout: Header -> reader_slots[1024] -> occ bitmap -> slots[num_slots] -> timers[capacity]
 * ================================================================ */

/* Single source of truth for the mmap region layout offsets.
 * Layout: Header -> reader_slots[1024] -> occ bitmap -> slots[num_slots] -> timers[capacity] */
typedef struct { uint64_t reader_slots, occ, slots, timers, total; } TwLayout;

static inline TwLayout tw_layout_for(uint32_t num_slots, uint32_t capacity) {
    TwLayout L;
    L.reader_slots = sizeof(TwHeader);
    L.occ          = L.reader_slots + (uint64_t)TW_READER_SLOTS * sizeof(TwReaderSlot);
    L.slots        = L.occ + TW_OCC_BYTES;
    L.slots        = (L.slots + 7) & ~(uint64_t)7;
    L.timers       = L.slots + (uint64_t)num_slots * sizeof(uint32_t);
    L.timers       = (L.timers + 7) & ~(uint64_t)7;
    L.total        = L.timers + (uint64_t)capacity * sizeof(TwTimer);
    return L;
}

static inline uint64_t tw_total_size(uint32_t num_slots, uint32_t capacity) {
    return tw_layout_for(num_slots, capacity).total;
}

static inline uint32_t *tw_slots(TwHandle *h) { return (uint32_t *)((char *)h->base + h->slots_off); }
static inline TwTimer  *tw_timer(TwHandle *h, uint64_t i) { return (TwTimer *)((char *)h->base + h->timers_off) + i; }

static inline void tw_init_header(void *base, uint32_t num_slots, uint32_t capacity, uint64_t total) {
    TwLayout L = tw_layout_for(num_slots, capacity);
    TwHeader *hdr = (TwHeader *)base;
    memset(base, 0, (size_t)L.total);
    uint32_t *slots = (uint32_t *)((char *)base + L.slots);
    for (uint32_t s = 0; s < num_slots; s++) slots[s] = TW_NIL;      /* all buckets empty */
    TwTimer *timers = (TwTimer *)((char *)base + L.timers);
    for (uint32_t i = 0; i < capacity; i++) {                        /* thread the free list */
        timers[i].next  = (i + 1 < capacity) ? (i + 1) : TW_NIL;
        timers[i].prev  = TW_NIL;
        timers[i].slot  = TW_NIL;
        timers[i].state = 0;
    }
    hdr->version          = TW_VERSION;
    hdr->num_slots        = num_slots;
    hdr->capacity         = capacity;
    hdr->now              = 0;
    hdr->cur              = 0;
    hdr->free_head        = capacity ? 0 : TW_NIL;
    hdr->count            = 0;
    hdr->slots_off        = L.slots;
    hdr->timers_off       = L.timers;
    hdr->total_size       = total;
    hdr->reader_slots_off = L.reader_slots;
    /* Publish magic LAST, as a release store: it is the commit point, so a
       creator killed before it leaves magic==0 and never a file mistaken for
       a valid one.  A kill during the field stores leaves one to remove by
       hand. */
    __atomic_store_n(&hdr->magic, TW_MAGIC, __ATOMIC_RELEASE);
    __atomic_thread_fence(__ATOMIC_SEQ_CST);
}

/* Layer B trusted bound: number of timers guaranteed within the real mapping.
 * Equals capacity for a valid wheel; every timer index from shared memory is
 * checked against it so a corrupt link can never drive an access out of bounds. */
static inline uint64_t tw_timers_max(TwHandle *h) {
    if (h->timers_off >= h->mmap_size) return 0;
    return (h->mmap_size - h->timers_off) / sizeof(TwTimer);
}
#define TW_TIMER_OK(h, i) ((uint32_t)(i) != TW_NIL && (uint64_t)(i) < (uint64_t)(h)->capacity)

/* Timer ids carry a per-slot generation in the high bits so a stale id -- whose
 * slot index has since fired/been freed and reused -- cannot cancel the unrelated
 * timer now occupying that slot.  Low 24 bits = timer index (capacity <= 2^24);
 * the rest = generation.  A timer's state word packs the active flag in bit 0 and
 * the generation in bits 1..31, bumped on each (re)activation and wrapping
 * after 2^31 reuses of a single slot. */
#define TW_ID_INDEX(id)      ((uint32_t)((uint64_t)(id) & 0xFFFFFFULL))
#define TW_ID_GEN(id)        ((uint64_t)(id) >> 24)
#define TW_MAKE_ID(gen, idx) (((uint64_t)(gen) << 24) | (uint64_t)(uint32_t)(idx))
#define TW_TIMER_ACTIVE(tm)  ((tm)->state & 1u)
#define TW_TIMER_GEN(tm)     ((tm)->state >> 1)

/* Validate a mapped header (shared by tw_create reopen and tw_open_fd). */
static inline int tw_validate_header(const TwHeader *hdr, uint64_t file_size) {
    if (hdr->magic != TW_MAGIC) return 0;
    if (hdr->version != TW_VERSION) return 0;
    if (hdr->num_slots < TW_MIN_SLOTS || hdr->num_slots > TW_MAX_SLOTS) return 0;
    if (hdr->capacity < TW_MIN_CAP || hdr->capacity > TW_MAX_CAP) return 0;
    if (hdr->cur >= hdr->num_slots) return 0;
    if (hdr->count > hdr->capacity) return 0;
    if (hdr->total_size != file_size) return 0;
    if (hdr->total_size != tw_total_size(hdr->num_slots, hdr->capacity)) return 0;
    TwLayout L = tw_layout_for(hdr->num_slots, hdr->capacity);
    if (hdr->reader_slots_off != L.reader_slots) return 0;
    if (hdr->slots_off != L.slots) return 0;
    if (hdr->timers_off != L.timers) return 0;
    return 1;
}

static inline TwHandle *tw_setup(void *base, size_t map_size,
                                 const char *path, int backing_fd, char *errbuf) {
    TwHeader hdr;
    memcpy(&hdr, base, sizeof hdr);   /* a peer can rewrite the header after the caller validated it */
    TwHandle *h = NULL;
    if (!tw_validate_header(&hdr, map_size)) TW_ERR("invalid timing-wheel file");
    else h = (TwHandle *)calloc(1, sizeof(TwHandle));
    if (!h) {
        munmap(base, map_size);
        if (backing_fd >= 0) close(backing_fd);
        return NULL;
    }
    h->hdr          = (TwHeader *)base;
    h->base         = base;
    h->reader_slots = (TwReaderSlot *)((uint8_t *)base + sizeof(TwHeader));  /* trusted layout, not the peer-writable header offset */
    h->occ          = (uint64_t *)((uint8_t *)base + tw_layout_for(0, 0).occ);  /* trusted layout offset (occ is geometry-independent) */
    h->slots_off    = hdr.slots_off;
    h->timers_off   = hdr.timers_off;
    h->num_slots    = hdr.num_slots;
    h->capacity     = hdr.capacity;
    h->mmap_size    = map_size;
    /* Layer B: clamp the cached capacity to the number of timers that actually fit */
    {
        uint64_t fit = tw_timers_max(h);
        if ((uint64_t)h->capacity > fit) h->capacity = (uint32_t)fit;
    }
    h->path         = path ? strdup(path) : NULL;
    if (path && h->path && path[0] != '/') {
        char *cwd = getcwd(NULL, 0);
        if (cwd) {
            size_t len = strlen(cwd) + strlen(path) + 2;
            h->unlink_path = (char *)malloc(len);
            if (h->unlink_path) snprintf(h->unlink_path, len, "%s/%s", cwd, path);
            free(cwd);
        }
    }
    if (path && (!h->path || (path[0] != '/' && !h->unlink_path))) {
        TW_ERR("backing path: %s", strerror(errno));
        free(h->unlink_path);
        free(h->path);
        free(h);
        munmap(base, map_size);
        if (backing_fd >= 0) close(backing_fd);
        return NULL;
    }
    h->backing_fd   = backing_fd;
    h->notify_fd    = -1;
    h->my_slot_idx  = UINT32_MAX;
    return h;
}

/* validate the requested wheel resolution + timer capacity */
static int tw_validate_args(uint64_t num_slots, uint64_t capacity, char *errbuf) {
    if (errbuf) errbuf[0] = '\0';
    if (num_slots < TW_MIN_SLOTS || num_slots > TW_MAX_SLOTS) { TW_ERR("num_slots must be between 1 and 2^24"); return 0; }
    if (capacity < TW_MIN_CAP || capacity > TW_MAX_CAP) { TW_ERR("capacity must be between 1 and 2^24"); return 0; }
    return 1;
}

/* Securely obtain a fd for a path-backed segment: create it exclusively
 * (O_CREAT|O_EXCL|O_NOFOLLOW at `mode`, default 0600 = owner-only), or, if it
 * already exists, attach to it (O_RDWR|O_NOFOLLOW, no O_CREAT). O_EXCL blocks a
 * pre-seeded or hard-linked file and O_NOFOLLOW a symlink swap, so a local
 * attacker can no longer redirect or poison the backing store through the path.
 * Cross-user sharing is opt-in via a wider `mode` (e.g. 0660); the caller still
 * validates the file's contents via tw_validate_header. */
static int tw_secure_open(const char *path, mode_t mode, char *errbuf) {
    for (int attempt = 0; attempt < 100; attempt++) {
        int fd = open(path, O_RDWR|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC, mode);
        if (fd >= 0) { (void)fchmod(fd, mode); return fd; }   /* exact mode: umask narrowed the O_EXCL create */
        if (errno != EEXIST) { TW_ERR("create %s: %s", path, strerror(errno)); return -1; }
        fd = open(path, O_RDWR|O_NOFOLLOW|O_CLOEXEC);
        if (fd >= 0) return fd;
        if (errno == ENOENT) continue;   /* creator unlinked between our two opens; retry */
        TW_ERR("open %s: %s", path, strerror(errno));  /* ELOOP => symlink rejected */
        return -1;
    }
    TW_ERR("open %s: create/attach kept racing", path);
    return -1;
}

/* True iff the whole file is zero -- what an abandoned mid-init
   creator leaves.  Lets recovery re-init only a provably-empty file, never
   one that merely starts with a zero word.  Cold path, so a byte scan is
   fine.  Read, not mapped: a read fault on a tmpfs hole allocates the page. */
static int tw_file_is_zero(int fd, uint64_t size) {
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
static int tw_reserve(int fd, uint64_t size) {
    const char *sp = getenv("DATA_TIMINGWHEEL_SHARED_SPARSE");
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

static TwHandle *tw_create(const char *path, uint64_t num_slots, uint64_t capacity, mode_t mode, char *errbuf) {
    if (!tw_validate_args(num_slots, capacity, errbuf)) return NULL;

    uint64_t total = tw_total_size((uint32_t)num_slots, (uint32_t)capacity);
    int anonymous = (path == NULL);
    int fd = -1;
    size_t map_size;
    void *base;

    if (anonymous) {
        map_size = (size_t)total;
        base = mmap(NULL, map_size, PROT_READ|PROT_WRITE, MAP_SHARED|MAP_ANONYMOUS, -1, 0);
        if (base == MAP_FAILED) { TW_ERR("mmap: %s", strerror(errno)); return NULL; }
    } else {
        fd = tw_secure_open(path, mode, errbuf);
        if (fd < 0) return NULL;
        if (flock(fd, LOCK_EX) < 0) { TW_ERR("flock: %s", strerror(errno)); close(fd); return NULL; }
        struct stat st;
        if (fstat(fd, &st) < 0) { TW_ERR("fstat: %s", strerror(errno)); flock(fd, LOCK_UN); close(fd); return NULL; }
        int is_new = (st.st_size == 0);
        if (!is_new && (uint64_t)st.st_size < sizeof(TwHeader)) {
            TW_ERR("%s: file too small (%lld)", path, (long long)st.st_size);
            flock(fd, LOCK_UN); close(fd); return NULL;
        }
        if (is_new && (st.st_uid != geteuid() || fchmod(fd, mode) < 0)) {
            TW_ERR("%s: refusing to initialize file not owned by us", path);
            flock(fd, LOCK_UN); close(fd); return NULL;
        }
        if (is_new && ftruncate(fd, (off_t)total) < 0) {
            TW_ERR("ftruncate: %s", strerror(errno)); flock(fd, LOCK_UN); close(fd); return NULL;
        }
        if (is_new && tw_reserve(fd, total) < 0) {
            TW_ERR("%s: cannot reserve %llu bytes: %s", path, (unsigned long long)total, strerror(errno));
            if (ftruncate(fd, 0) < 0) { /* best effort */ }
            flock(fd, LOCK_UN); close(fd); return NULL;
        }
        map_size = is_new ? (size_t)total : (size_t)st.st_size;
        base = mmap(NULL, map_size, PROT_READ|PROT_WRITE, MAP_SHARED, fd, 0);
        if (base == MAP_FAILED) {
            TW_ERR("mmap: %s", strerror(errno));
            if (is_new && ftruncate(fd, 0) < 0) { /* best effort */ }
            flock(fd, LOCK_UN); close(fd); return NULL;
        }
        if (!is_new) {
            if (!tw_validate_header((TwHeader *)base, (uint64_t)st.st_size)) {
                /* Recover an abandoned mid-init file: a creator killed
                 * between the ftruncate and the header init leaves a
                 * full-size, all-zero (magic==0) file that would brick every
                 * future open of this path.  Re-initialize ONLY when it is
                 * exactly our size, still uninitialized, and owned by us;
                 * anything else still errors. */
                if (((TwHeader *)base)->magic == 0 && (uint64_t)st.st_size == total
                    && st.st_uid == geteuid() && tw_file_is_zero(fd, map_size)) {
                    if (fchmod(fd, mode) < 0) {
                        TW_ERR("%s: fchmod: %s", path, strerror(errno));
                        munmap(base, map_size); flock(fd, LOCK_UN); close(fd); return NULL;
                    }
                    if (tw_reserve(fd, total) < 0) {
                        TW_ERR("%s: cannot reserve %llu bytes: %s", path, (unsigned long long)total, strerror(errno));
                        munmap(base, map_size); flock(fd, LOCK_UN); close(fd); return NULL;
                    }
                    tw_init_header(base, (uint32_t)num_slots, (uint32_t)capacity, total);
                    flock(fd, LOCK_UN); close(fd);
                    return tw_setup(base, map_size, path, -1, errbuf);
                }
                if (((TwHeader *)base)->magic == 0 && (uint64_t)st.st_size == total
                    && st.st_uid == geteuid()) {
                    TW_ERR("%s: incomplete timing-wheel file left by an interrupted create; remove it and retry", path);
                    munmap(base, map_size); flock(fd, LOCK_UN); close(fd); return NULL;
                }
                TW_ERR("invalid timing-wheel file"); munmap(base, map_size); flock(fd, LOCK_UN); close(fd); return NULL;
            }
            flock(fd, LOCK_UN); close(fd);
            return tw_setup(base, map_size, path, -1, errbuf);
        }
    }
    tw_init_header(base, (uint32_t)num_slots, (uint32_t)capacity, total);
    if (fd >= 0) { flock(fd, LOCK_UN); close(fd); }
    return tw_setup(base, map_size, path, -1, errbuf);
}

static TwHandle *tw_create_memfd(const char *name, uint64_t num_slots, uint64_t capacity, char *errbuf) {
    if (!tw_validate_args(num_slots, capacity, errbuf)) return NULL;

    uint64_t total = tw_total_size((uint32_t)num_slots, (uint32_t)capacity);
    int fd = memfd_create(name ? name : "timingwheel", MFD_CLOEXEC | MFD_ALLOW_SEALING);
    if (fd < 0) { TW_ERR("memfd_create: %s", strerror(errno)); return NULL; }
    if (ftruncate(fd, (off_t)total) < 0) {
        TW_ERR("ftruncate: %s", strerror(errno)); close(fd); return NULL;
    }
    if (tw_reserve(fd, total) < 0) {
        TW_ERR("memfd: cannot reserve %llu bytes: %s", (unsigned long long)total, strerror(errno));
        close(fd); return NULL;
    }
    (void)fcntl(fd, F_ADD_SEALS, F_SEAL_SHRINK | F_SEAL_GROW);
    void *base = mmap(NULL, (size_t)total, PROT_READ|PROT_WRITE, MAP_SHARED, fd, 0);
    if (base == MAP_FAILED) { TW_ERR("mmap: %s", strerror(errno)); close(fd); return NULL; }
    tw_init_header(base, (uint32_t)num_slots, (uint32_t)capacity, total);
    return tw_setup(base, (size_t)total, NULL, fd, errbuf);
}

static TwHandle *tw_open_fd(int fd, char *errbuf) {
    if (errbuf) errbuf[0] = '\0';
    struct stat st;
    if (fstat(fd, &st) < 0) { TW_ERR("fstat: %s", strerror(errno)); return NULL; }
    if ((uint64_t)st.st_size < sizeof(TwHeader)) { TW_ERR("too small"); return NULL; }
    /* before mmap: a creator may truncate the file until it has set magic */
    uint32_t magic;
    if (pread(fd, &magic, sizeof magic, offsetof(TwHeader, magic)) != (ssize_t)sizeof magic || magic != TW_MAGIC) {
        TW_ERR("invalid timing-wheel table"); return NULL;
    }
    size_t ms = (size_t)st.st_size;
    void *base = mmap(NULL, ms, PROT_READ|PROT_WRITE, MAP_SHARED, fd, 0);
    if (base == MAP_FAILED) { TW_ERR("mmap: %s", strerror(errno)); return NULL; }
    if (!tw_validate_header((TwHeader *)base, (uint64_t)st.st_size)) {
        TW_ERR("invalid timing-wheel table"); munmap(base, ms); return NULL;
    }
    int myfd = fcntl(fd, F_DUPFD_CLOEXEC, 0);
    if (myfd < 0) { TW_ERR("fcntl: %s", strerror(errno)); munmap(base, ms); return NULL; }
    return tw_setup(base, ms, NULL, myfd, errbuf);
}

static void tw_destroy(TwHandle *h) {
    if (!h) return;
    /* Release our reader slot on clean teardown (else short-lived-reader churn
     * exhausts the slot table); skip if a read lock is still held (rdepth>0). */
    if (h->reader_slots && h->my_slot_idx != UINT32_MAX && h->cached_pid &&
        h->cached_fork_gen == __atomic_load_n(&tw_fork_gen, __ATOMIC_RELAXED) &&
        __atomic_load_n(&h->reader_slots[h->my_slot_idx].rdepth, __ATOMIC_ACQUIRE) == 0) {
        /* Clear our occ bit BEFORE freeing the slot: we still own the pid so no
         * claimant can take the slot mid-clear, and rdepth==0 so no writer needs
         * to see us.  (A crash skips this -> the bit is reclaimed lazily by a
         * writer scan / re-claim, same as the pid.) */
        tw_occ_clear(h, h->my_slot_idx);
        uint32_t expected = h->cached_pid;
        __atomic_compare_exchange_n(&h->reader_slots[h->my_slot_idx].pid,
                &expected, 0, 0, __ATOMIC_RELEASE, __ATOMIC_RELAXED);
    }
    if (h->notify_fd >= 0) close(h->notify_fd);
    if (h->backing_fd >= 0) close(h->backing_fd);
    if (h->base) munmap(h->base, h->mmap_size);
    free(h->unlink_path);
    free(h->path);
    free(h);
}

static int tw_create_eventfd(TwHandle *h) {
    if (h->notify_fd >= 0) return h->notify_fd;
    int fd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
    if (fd >= 0) h->notify_fd = fd;
    return fd;
}

static int tw_notify(TwHandle *h) {
    if (h->notify_fd < 0) return 0;
    uint64_t v = 1;
    ssize_t n;
    do { n = write(h->notify_fd, &v, sizeof(v)); } while (n < 0 && errno == EINTR);
    return n == sizeof(v);
}

static int tw_eventfd_consume(TwHandle *h, uint64_t *v) {
    if (h->notify_fd < 0) return 0;
    ssize_t n;
    do { n = read(h->notify_fd, v, sizeof(*v)); } while (n < 0 && errno == EINTR);
    return n == sizeof(*v);
}

static inline int tw_msync(TwHandle *h) {
    if (!h || !h->base) return 0;
    return msync(h->base, h->mmap_size, MS_SYNC);
}

/* ================================================================
 * Timing-wheel operations (callers hold the lock)
 *
 * A single-level hashed wheel of num_slots buckets.  A timer due in `delay`
 * ticks goes into bucket (cur + delay) % num_slots with rounds = (delay-1) /
 * num_slots full rotations to wait; each time the hand passes its bucket the
 * timer either fires (rounds == 0) or decrements a round.  Timers live in a
 * fixed pool with a free list; each bucket is a doubly-linked list (prev/next)
 * so cancellation is O(1).  All timer indices read from shared memory are bounds
 * checked, so a corrupt link can never drive an out-of-mapping access.
 * ================================================================ */

/* unlink timer `t` from its current bucket's doubly-linked list */
static void tw_unlink(TwHandle *h, uint32_t t) {
    TwTimer *tm = tw_timer(h, t);
    uint32_t pv = tm->prev, nx = tm->next;
    if (TW_TIMER_OK(h, pv)) tw_timer(h, pv)->next = nx;
    else if (tm->slot < h->num_slots) tw_slots(h)[tm->slot] = nx;   /* t was the head */
    if (TW_TIMER_OK(h, nx)) tw_timer(h, nx)->prev = pv;
}

/* return timer `t` to the free list (caller has already unlinked it) */
static void tw_free(TwHandle *h, uint32_t t) {
    TwTimer *tm = tw_timer(h, t);
    tm->state &= ~1u;                                      /* clear active bit; KEEP generation so a
                                                              stale id cannot match after slot reuse */
    tm->prev  = TW_NIL;
    tm->slot  = TW_NIL;
    tm->next  = h->hdr->free_head;
    __atomic_signal_fence(__ATOMIC_SEQ_CST);
    h->hdr->free_head = t;
}

/* schedule a timer to fire in `delay` ticks (>= 1); returns its id, or -1 if the
 * pool is full.  (caller holds the write lock) */
static int64_t tw_add_locked(TwHandle *h, uint64_t delay, uint64_t payload) {
    if (h->num_slots == 0 || h->capacity == 0) return -1;
    uint32_t t = h->hdr->free_head;
    if (!TW_TIMER_OK(h, t)) return -1;                     /* full (or corrupt free head) */
    if (TW_TIMER_ACTIVE(tw_timer(h, t))) return -1;        /* Layer B: free head points at an
                                                              active timer -- refuse, don't alias it */
    if (delay < 1) delay = 1;                              /* minimum effective delay is one tick */
    h->hdr->free_head = tw_timer(h, t)->next;              /* pop the free list */

    uint32_t slot = (uint32_t)(((uint64_t)h->hdr->cur + delay) % h->num_slots);
    uint64_t rounds = (delay - 1) / h->num_slots;

    TwTimer *tm = tw_timer(h, t);
    uint32_t gen = (uint32_t)(tm->state + 2u) >> 1;        /* increment the packed generation before extracting it */
    if (!gen) gen = 1;
    tm->payload = payload;
    tm->rounds  = rounds;
    tm->slot    = slot;
    /* Recovery relinks every active timer into its slot's bucket. */
    __atomic_signal_fence(__ATOMIC_SEQ_CST);
    tm->state   = (gen << 1) | 1u;                         /* active flag (bit0) + generation */
    tm->prev    = TW_NIL;
    uint32_t head = tw_slots(h)[slot];                     /* prepend to the bucket */
    tm->next = head;
    tw_slots(h)[slot] = t;
    if (TW_TIMER_OK(h, head)) tw_timer(h, head)->prev = t;
    h->hdr->count++;
    return (int64_t)TW_MAKE_ID(gen, t);
}

/* cancel timer `t`; returns 1 if it was active and is now removed, else 0.
 * (caller holds the write lock) */
static int tw_cancel_locked(TwHandle *h, uint64_t id) {
    uint32_t idx = TW_ID_INDEX(id);
    if (!TW_TIMER_OK(h, idx)) return 0;
    TwTimer *tm = tw_timer(h, idx);
    if (!TW_TIMER_ACTIVE(tm) || TW_TIMER_GEN(tm) != TW_ID_GEN(id))
        return 0;                                          /* free/already fired, or a stale id
                                                              whose slot index has been reused */
    tw_unlink(h, idx);
    tw_free(h, idx);
    if (h->hdr->count) h->hdr->count--;
    return 1;
}

/* advance the wheel by `ticks`, collecting fired payloads into out[] (capped at
 * out_cap); returns the number fired.  (caller holds the write lock) */
static uint64_t tw_advance_locked(TwHandle *h, uint64_t ticks, uint64_t *out, uint64_t out_cap) {
    uint64_t fired = 0;
    if (h->num_slots == 0) return 0;
    for (uint64_t k = 0; k < ticks; k++) {
        h->hdr->now++;
        uint32_t nc = (uint32_t)(((uint64_t)h->hdr->cur + 1) % h->num_slots);
        h->hdr->cur = nc;
        uint32_t t = tw_slots(h)[nc];   /* index by the trusted local, never a peer-writable reload */
        uint64_t guard = 0;
        while (TW_TIMER_OK(h, t) && guard++ <= (uint64_t)h->capacity) {
            TwTimer *tm = tw_timer(h, t);
            if (!TW_TIMER_ACTIVE(tm)) break;               /* Layer B: a corrupt link led into a
                                                              freed/free-list node -- stop the walk */
            uint32_t nx = tm->next;
            if (tm->rounds == 0) {                         /* due now: fire */
                tw_unlink(h, t);
                tw_free(h, t);
                if (h->hdr->count) h->hdr->count--;
                if (fired < out_cap) out[fired++] = tm->payload;   /* cap BOTH the write and the count */
            } else {
                tm->rounds--;                              /* one rotation closer */
            }
            t = nx;
        }
    }
    return fired;
}

static inline uint64_t tw_slots_max(TwHandle *h) {
    uint64_t ns = h->num_slots;
    uint64_t smax = (h->slots_off < h->mmap_size) ? (h->mmap_size - h->slots_off) / sizeof(uint32_t) : 0;
    return ns > smax ? smax : ns;                          /* Layer B */
}

static uint64_t tw_slot_distance(TwHandle *h, uint32_t cur, uint32_t slot) {
    return slot > cur ? slot - cur : (uint64_t)h->num_slots + slot - cur;
}

static uint64_t tw_next_due_locked(TwHandle *h) {
    TwHeader *hdr = h->hdr;
    if (!hdr->count) return 0;
    if (hdr->next_due && hdr->next_due_ops == hdr->stat_ops) return hdr->next_due;
    uint64_t now = hdr->now, best = 0;
    uint32_t cur = hdr->cur % h->num_slots;
    for (uint32_t i = 0; i < h->capacity; i++) {
        TwTimer *tm = tw_timer(h, i);
        if (!TW_TIMER_ACTIVE(tm) || tm->slot >= h->num_slots) continue;
        uint64_t first = tw_slot_distance(h, cur, tm->slot);
        uint64_t room = UINT64_MAX - now;
        uint64_t tick = first > room || tm->rounds > (room - first) / h->num_slots
                      ? UINT64_MAX : now + first + tm->rounds * h->num_slots;
        if (!best || tick < best) best = tick;
    }
    return best;
}

typedef struct {
    uint64_t elapsed;
    uint32_t timer;
    uint32_t order;
} TwDue;

static int tw_due_cmp(const void *a, const void *b) {
    const TwDue *x = a, *y = b;
    if (x->elapsed != y->elapsed) return x->elapsed < y->elapsed ? -1 : 1;
    return (x->order > y->order) - (x->order < y->order);
}

static void tw_finish_advance(TwHandle *h) {
    TwHeader *hdr = h->hdr;
    uint64_t tick = hdr->advance_tick;
    if (hdr->op == TW_OP_ADVANCE_ROUNDS) {
        uint64_t now = hdr->now, elapsed = tick >= now ? tick - now : 0;
        uint32_t cur = hdr->cur % h->num_slots;
        for (uint32_t i = 0; i < h->capacity; i++) {
            TwTimer *tm = tw_timer(h, i);
            uint64_t rounds = tm->rounds;
            if (!TW_TIMER_ACTIVE(tm) || tm->slot >= h->num_slots || (rounds & TW_ROUNDS_ADJUSTED)) continue;
            uint64_t first = tw_slot_distance(h, cur, tm->slot);
            if (first > elapsed) continue;
            uint64_t visits = 1 + (elapsed - first) / h->num_slots;
            if (visits > rounds) visits = rounds;
            /* The high bit makes a completed subtraction safe to replay after a crash. */
            __atomic_store_n(&tm->rounds, (rounds - visits) | TW_ROUNDS_ADJUSTED, __ATOMIC_RELAXED);
        }
        __atomic_thread_fence(__ATOMIC_SEQ_CST);
        hdr->op = TW_OP_ADVANCE_CLOCK;
        __atomic_thread_fence(__ATOMIC_SEQ_CST);
    }
    hdr->now = tick;
    hdr->cur = (uint32_t)(tick % h->num_slots);
    for (uint32_t i = 0; i < h->capacity; i++) {
        TwTimer *tm = tw_timer(h, i);
        if (tm->rounds & TW_ROUNDS_ADJUSTED) tm->rounds &= ~TW_ROUNDS_ADJUSTED;
    }
    __atomic_thread_fence(__ATOMIC_SEQ_CST);
    hdr->op = 0;
}

static uint32_t tw_find_due(TwHandle *h, uint64_t elapsed, TwDue *due, uint32_t cap) {
    if (!cap) return 0;
    TwHeader *hdr = h->hdr;
    uint32_t ns = h->num_slots, cur = hdr->cur % ns;
    uint32_t limit = elapsed < ns ? (uint32_t)elapsed : ns;
    int scan_timers = h->capacity < limit;
    uint32_t candidates = scan_timers ? h->capacity : limit;
    uint32_t found = 0, *slots = tw_slots(h);
    for (uint32_t i = 0; i < candidates; i++) {
        uint64_t first = (uint64_t)i + 1;
        uint32_t slot;
        if (scan_timers) {
            TwTimer *tm = tw_timer(h, i);
            slot = tm->slot;
            if (!TW_TIMER_ACTIVE(tm) || slot >= ns || slots[slot] != i) continue;
            first = tw_slot_distance(h, cur, slot);
            if (first > limit) continue;
        } else {
            slot = (cur + first) % ns;
        }
        uint32_t t = slots[slot];
        for (uint32_t visited = 0; TW_TIMER_OK(h, t) && visited < h->capacity; visited++) {
            TwTimer *tm = tw_timer(h, t);
            if (!TW_TIMER_ACTIVE(tm) || tm->slot != slot) break;
            uint64_t rounds = tm->rounds;
            if (rounds <= (elapsed - first) / ns) {
                if (due) due[found] = (TwDue){first + rounds * ns, t, found};
                if (++found == cap) return found;
            }
            t = tm->next;
        }
    }
    return found;
}

static uint64_t tw_advance_to_locked(TwHandle *h, uint64_t now, uint64_t tick,
                                    TwDue *due, uint64_t *out, uint32_t cap) {
    TwHeader *hdr = h->hdr;
    uint64_t elapsed = tick - now;
    uint32_t fired = 0;
    if (hdr->count && elapsed <= TW_ADVANCE_SHORT) return tw_advance_locked(h, elapsed, out, cap);
    if (cap) {
        uint32_t found = tw_find_due(h, elapsed, due, cap);
        qsort(due, found, sizeof(*due), tw_due_cmp);
        for (uint32_t i = 0; i < found; i++) {
            uint32_t t = due[i].timer;
            TwTimer *tm = tw_timer(h, t);
            if (!TW_TIMER_ACTIVE(tm)) continue;
            out[fired++] = tm->payload;
            tw_unlink(h, t);
            tw_free(h, t);
            if (hdr->count) hdr->count--;
        }
    }
    if (hdr->count) {
        hdr->advance_tick = tick;
        __atomic_thread_fence(__ATOMIC_SEQ_CST);
        hdr->op = TW_OP_ADVANCE_ROUNDS;
        __atomic_thread_fence(__ATOMIC_SEQ_CST);
        tw_finish_advance(h);
    } else {
        __atomic_store_n(&hdr->now, tick, __ATOMIC_RELAXED);
        hdr->cur = (uint32_t)(tick % h->num_slots);
    }
    return fired;
}

/* reset to an empty wheel: rethread the free list, clear the buckets, reset time.
 * (caller holds the write lock) */
static inline void tw_clear_locked(TwHandle *h) {
    h->hdr->op = TW_OP_CLEAR;
    __atomic_signal_fence(__ATOMIC_SEQ_CST);
    uint64_t ns = tw_slots_max(h), cap = h->capacity;
    uint64_t tmax = tw_timers_max(h);
    if (cap > tmax) cap = tmax;
    uint32_t *slots = tw_slots(h);
    for (uint64_t s = 0; s < ns; s++) slots[s] = TW_NIL;
    for (uint64_t i = 0; i < cap; i++) {
        TwTimer *tm = tw_timer(h, i);
        tm->next  = (i + 1 < cap) ? (uint32_t)(i + 1) : TW_NIL;
        tm->prev  = TW_NIL;
        tm->slot  = TW_NIL;
        tm->state &= ~1u;                                  /* clear active bit; keep generation */
    }
    h->hdr->now = 0;
    h->hdr->cur = 0;
    h->hdr->count = 0;
    h->hdr->free_head = cap ? 0 : TW_NIL;
    __atomic_signal_fence(__ATOMIC_SEQ_CST);
    h->hdr->op = 0;
}

/* A clear killed part-way left its op word set: run it again from scratch.
 * Otherwise an add, cancel or advance may have left links half made: put every
 * active timer back in its slot's bucket and every other one on the free list,
 * and re-derive count and cur.  Idempotent. */
static void tw_repair_locked(TwHandle *h) {
    TwHeader *hdr = h->hdr;
    hdr->next_due = 0;
    if (hdr->op == TW_OP_CLEAR) { tw_clear_locked(h); return; }
    if (hdr->op == TW_OP_ADVANCE_ROUNDS || hdr->op == TW_OP_ADVANCE_CLOCK)
        tw_finish_advance(h);
    uint64_t ns = tw_slots_max(h), cap = h->capacity, count = 0;
    uint64_t tmax = tw_timers_max(h);
    if (cap > tmax) cap = tmax;
    if (ns == 0) return;
    uint32_t *slots = tw_slots(h), free_head = TW_NIL;
    for (uint64_t s = 0; s < ns; s++) slots[s] = TW_NIL;
    for (uint64_t i = cap; i-- > 0; ) {
        TwTimer *tm = tw_timer(h, i);
        tm->prev = TW_NIL;
        if (TW_TIMER_ACTIVE(tm) && tm->slot < ns) {
            tm->next = slots[tm->slot];
            if (tm->next != TW_NIL) tw_timer(h, tm->next)->prev = (uint32_t)i;
            slots[tm->slot] = (uint32_t)i;
            count++;
        } else {
            tm->state &= ~1u;
            tm->slot = TW_NIL;
            tm->next = free_head;
            free_head = (uint32_t)i;
        }
    }
    hdr->free_head = free_head;
    hdr->count = count;
    hdr->cur = (uint32_t)(hdr->now % ns);
}

#endif /* TW_H */
