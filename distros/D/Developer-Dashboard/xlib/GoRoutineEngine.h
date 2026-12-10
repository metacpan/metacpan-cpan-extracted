/* GoRoutineEngine.h - the GoRoutine engine core (R592/R643).
 *
 * The engine lives in C under the Perl API, as the module already
 * does: the XS access layer is C, and this header carries the
 * engine's own machinery - the named channel registry with its
 * queues, the dynamic slot logic and close state, and the engine's
 * own threading for running Perl callbacks in parallel.
 *
 * Threading here is the engine's own: native operating system
 * threads created and joined inside the XS layer, each carrying a
 * Perl interpreter the engine clones and owns through the C API.
 * No Perl-level threads machinery is used anywhere: no Perl code
 * loads a threads module, creates a thread, or shares a variable.
 * The exported Perl surface stays go, channel, choose, waitgroup,
 * wait_all and context.
 *
 * Values cross between interpreters as frozen byte strings (the
 * Perl layer freezes on send and thaws on receive with the transport codec),
 * so the registry itself only ever holds bytes and never touches
 * an SV owned by another interpreter.
 *
 * Single translation unit only, like GoRoutineEvent.h: this header
 * defines static globals and functions and is included exactly
 * once, from HtmlEscape.xs.
 */
#ifndef GOROUTINE_ENGINE_H
#define GOROUTINE_ENGINE_H

#include <stdlib.h>
#include <string.h>
#include <stdint.h>

#ifdef _WIN32
#  include <windows.h>
   typedef CRITICAL_SECTION eng_mutex_t;
   typedef CONDITION_VARIABLE eng_cond_t;
   typedef HANDLE eng_thread_t;
#  define ENG_MUTEX_INIT(m)   InitializeCriticalSection(m)
#  define ENG_MUTEX_LOCK(m)   EnterCriticalSection(m)
#  define ENG_MUTEX_UNLOCK(m) LeaveCriticalSection(m)
#  define ENG_COND_INIT(c)    InitializeConditionVariable(c)
#  define ENG_COND_WAIT(c, m) SleepConditionVariableCS((c), (m), INFINITE)
#  define ENG_COND_SIGNAL(c)  WakeConditionVariable(c)
#  define ENG_COND_BCAST(c)   WakeAllConditionVariable(c)
#else
#  include <pthread.h>
   typedef pthread_mutex_t eng_mutex_t;
   typedef pthread_cond_t eng_cond_t;
   typedef pthread_t eng_thread_t;
#  define ENG_MUTEX_INIT(m)   pthread_mutex_init((m), NULL)
#  define ENG_MUTEX_LOCK(m)   pthread_mutex_lock(m)
#  define ENG_MUTEX_UNLOCK(m) pthread_mutex_unlock(m)
#  define ENG_COND_INIT(c)    pthread_cond_init((c), NULL)
#  define ENG_COND_WAIT(c, m) pthread_cond_wait((c), (m))
#  define ENG_COND_SIGNAL(c)  pthread_cond_signal(c)
#  define ENG_COND_BCAST(c)   pthread_cond_broadcast(c)
#endif

/* ---- channel registry ------------------------------------------- */

typedef struct eng_blob {
    char            *data;
    size_t           len;
    struct eng_blob *next;
} eng_blob_t;

typedef struct eng_chan {
    char             *name;
    long              slot;      /* queue capacity; 0 = rendezvous */
    int               closed;
    unsigned long     gen;       /* bumped on every state change */
    long              qlen;
    eng_blob_t       *head;
    eng_blob_t       *tail;
    long              waiting_receivers;
    long              waiting_senders;
    eng_mutex_t       mutex;
    eng_cond_t        cond;
    struct eng_chan  *next;
} eng_chan_t;

static eng_chan_t *eng_channels = NULL;
static eng_mutex_t eng_registry_mutex;
static int         eng_registry_ready = 0;

static void eng_registry_init(void)
{
    ENG_MUTEX_INIT(&eng_registry_mutex);
    eng_registry_ready = 1;
}

#ifdef _WIN32
static INIT_ONCE eng_registry_once = INIT_ONCE_STATIC_INIT;
static BOOL CALLBACK eng_registry_init_once(PINIT_ONCE once, PVOID param, PVOID *context)
{
    (void)once; (void)param; (void)context;
    eng_registry_init();
    return TRUE;
}
#else
static pthread_once_t eng_registry_once = PTHREAD_ONCE_INIT;
#endif

/* One-time initialisation, here and for the two domains below:
 * the platform once primitive runs the init exactly once however
 * many first callers arrive together, and a caller that arrives
 * while the init runs waits for it, so no caller can lock a
 * half-initialised mutex or initialise one twice. The shape this
 * replaces - a plain flag checked with no lock - let two first
 * callers interleave exactly that way (Q, PR 178). */
static void eng_ensure_registry(void)
{
#ifdef _WIN32
    InitOnceExecuteOnce(&eng_registry_once, eng_registry_init_once, NULL, NULL);
#else
    pthread_once(&eng_registry_once, eng_registry_init);
#endif
}

/* ---- the transport owner pool -----------------------------------
 * The registry's C buffers cross interpreters by design: a channel
 * payload is allocated by whichever interpreter sends and freed by
 * whichever interpreter receives. On a build where the plain
 * allocator names resolve to the current interpreter's own pool
 * (the Windows construction), that free lands in the wrong pool
 * and the process dies at the receive: "Free to wrong pool", the
 * crash family the item 55 ladders convicted on 6 Dec 2026
 * (D1 by reading, D2 and D4 by experiment; the codec exonerated
 * by D3). The discipline the fix enforces: every allocation and
 * free in the registry family is performed under one recorded
 * interpreter context, the engine's owner - the first interpreter
 * to start a routine, recorded in eng_go - so no allocation ever
 * crosses pools. The helpers below switch the calling thread to
 * the owner for the single allocator call and restore the caller's
 * context after; the wrapped region contains only the allocator
 * call itself, never a Perl API call. Before the owner is
 * recorded only one interpreter exists, so the guard is a no-op
 * exactly when it can safely be one. Without multiplicity there is
 * one interpreter and one pool, and the helpers are the plain
 * calls. */
static PerlInterpreter *eng_main_interp = NULL;

#ifdef MULTIPLICITY
static PerlInterpreter *eng_pool_enter(void)
{
    PerlInterpreter *mine = PERL_GET_CONTEXT;
    if (eng_main_interp && mine != eng_main_interp)
        PERL_SET_CONTEXT(eng_main_interp);
    return mine;
}

static void eng_pool_leave(PerlInterpreter *mine)
{
    if (eng_main_interp && mine != eng_main_interp)
        PERL_SET_CONTEXT(mine);
}
#endif

static void *eng_pool_malloc(size_t len)
{
#ifdef MULTIPLICITY
    PerlInterpreter *mine = eng_pool_enter();
    void *p = malloc(len);
    eng_pool_leave(mine);
    return p;
#else
    return malloc(len);
#endif
}

static void *eng_pool_calloc(size_t count, size_t size)
{
    size_t total;
    void *p;
    /* The multiplication is guarded before it happens: a wrapped
     * product would allocate a small block and then memset the
     * unwrapped length over it (Q, PR 178). */
    if (size != 0 && count > SIZE_MAX / size) return NULL;
    total = count * size;
    p = eng_pool_malloc(total);
    if (p) memset(p, 0, total);
    return p;
}

static char *eng_pool_strdup(const char *s)
{
    size_t len = strlen(s) + 1;
    char *p = (char *)eng_pool_malloc(len);
    if (p) memcpy(p, s, len);
    return p;
}

static void eng_pool_free(void *p)
{
    if (!p) return;
#ifdef MULTIPLICITY
    {
        PerlInterpreter *mine = eng_pool_enter();
        free(p);
        eng_pool_leave(mine);
    }
#else
    free(p);
#endif
}

/* ---- registry-wide change counter -------------------------------
 * Every channel mutation (send, receive, slot, close, waiter
 * registration, in the blocking and try forms alike) notes a
 * change here as well as on its own channel. A waiter that cares
 * about several channels at once (choose) sleeps on this counter
 * instead of on one channel's generation in rotation: sleeping on
 * one channel meant a value delivered on another did not wake the
 * waiter, so a state change that landed later could compete with
 * a value that had already been delivered (the R664 K13 defect:
 * a context(after) watcher slept on the done channel while its
 * stop value sat queued, and a prompt cancel then fired a
 * callback that had already been stopped). The counter is read
 * BEFORE the waiter's readiness scan, so a change that lands
 * during the scan is never slept through. */
static eng_mutex_t eng_any_mutex;
static eng_cond_t eng_any_cond;
static unsigned long eng_any_counter = 0;
static int eng_any_ready = 0;

static void eng_any_init(void)
{
    ENG_MUTEX_INIT(&eng_any_mutex);
    ENG_COND_INIT(&eng_any_cond);
    eng_any_ready = 1;
}

#ifdef _WIN32
static INIT_ONCE eng_any_once = INIT_ONCE_STATIC_INIT;
static BOOL CALLBACK eng_any_init_once(PINIT_ONCE once, PVOID param, PVOID *context)
{
    (void)once; (void)param; (void)context;
    eng_any_init();
    return TRUE;
}
#else
static pthread_once_t eng_any_once = PTHREAD_ONCE_INIT;
#endif

static void eng_ensure_any(void)
{
#ifdef _WIN32
    InitOnceExecuteOnce(&eng_any_once, eng_any_init_once, NULL, NULL);
#else
    pthread_once(&eng_any_once, eng_any_init);
#endif
}

static void eng_note_change(void)
{
    eng_ensure_any();
    ENG_MUTEX_LOCK(&eng_any_mutex);
    eng_any_counter++;
    ENG_COND_BCAST(&eng_any_cond);
    ENG_MUTEX_UNLOCK(&eng_any_mutex);
}

static unsigned long eng_any_gen(void)
{
    unsigned long seen;
    eng_ensure_any();
    ENG_MUTEX_LOCK(&eng_any_mutex);
    seen = eng_any_counter;
    ENG_MUTEX_UNLOCK(&eng_any_mutex);
    return seen;
}

/* eng_any_wait: sleep while the registry-wide counter still
 * equals the value the caller read before its readiness scan, up
 * to the timeout. Returns 1 when the counter moved, 0 on timeout. */
static int eng_any_wait(unsigned long seen, long timeout_ms)
{
    int changed;
    eng_ensure_any();
    ENG_MUTEX_LOCK(&eng_any_mutex);
    if (eng_any_counter == seen && timeout_ms > 0) {
#ifdef _WIN32
        SleepConditionVariableCS(&eng_any_cond, &eng_any_mutex, (DWORD)timeout_ms);
#else
        struct timespec ts;
        clock_gettime(CLOCK_REALTIME, &ts);
        ts.tv_sec += timeout_ms / 1000;
        ts.tv_nsec += (timeout_ms % 1000) * 1000000L;
        if (ts.tv_nsec >= 1000000000L) { ts.tv_sec++; ts.tv_nsec -= 1000000000L; }
        pthread_cond_timedwait(&eng_any_cond, &eng_any_mutex, &ts);
#endif
    }
    changed = (eng_any_counter != seen) ? 1 : 0;
    ENG_MUTEX_UNLOCK(&eng_any_mutex);
    return changed;
}

/* Find the channel for a name, creating it on first use. The
 * returned channel is NOT locked; callers lock its own mutex.
 * Creation happens OUTSIDE the registry lock: the pool allocation
 * switches the calling thread to the owner interpreter's context,
 * and that switch does not belong inside the registry lock's hold
 * time. The name is duplicated before anything is linked, and a
 * failed duplication fails the lookup cleanly - a node is never
 * linked with a NULL name, which the registry walk would strcmp
 * against (Q, PR 178). A creator that loses the race to link frees
 * its spare node and returns the node that won. */
static eng_chan_t *eng_chan_find(const char *name)
{
    eng_chan_t *ch;
    eng_ensure_registry();
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    for (ch = eng_channels; ch; ch = ch->next) {
        if (strcmp(ch->name, name) == 0) {
            ENG_MUTEX_UNLOCK(&eng_registry_mutex);
            return ch;
        }
    }
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    ch = (eng_chan_t *)eng_pool_calloc(1, sizeof(eng_chan_t));
    if (!ch) return NULL;
    ch->name = eng_pool_strdup(name);
    if (!ch->name) {
        eng_pool_free(ch);
        return NULL;
    }
    ch->slot = 0;
    ENG_MUTEX_INIT(&ch->mutex);
    ENG_COND_INIT(&ch->cond);
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    {
        eng_chan_t *existing;
        for (existing = eng_channels; existing; existing = existing->next) {
            if (strcmp(existing->name, name) == 0) break;
        }
        if (existing) {
            ENG_MUTEX_UNLOCK(&eng_registry_mutex);
            eng_pool_free(ch->name);
            eng_pool_free(ch);
            return existing;
        }
    }
    ch->next = eng_channels;
    eng_channels = ch;
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    return ch;
}

/* Result codes for the channel operations. The XS layer turns the
 * negative ones into deaths in the calling interpreter, so an error
 * is raised on the thread that made the call. */
#define ENG_OK            0
#define ENG_CLOSED_SEND  -1   /* send attempted on a closed channel */
#define ENG_ALREADY      -2   /* close attempted on a closed channel */
#define ENG_NOMEM        -3

/* eng_chan_send: queue one frozen value, waiting while the queue
 * is at the slot bound. With a zero slot the send waits until a
 * receiver is waiting, then hands over through the queue head. */
static int eng_chan_send(pTHX_ const char *name, const char *data, size_t len)
{
    eng_chan_t *ch = eng_chan_find(name);
    eng_blob_t *blob;
    if (!ch) return ENG_NOMEM;
    blob = (eng_blob_t *)eng_pool_malloc(sizeof(eng_blob_t));
    if (!blob) return ENG_NOMEM;
    blob->data = (char *)eng_pool_malloc(len ? len : 1);
    if (!blob->data) { eng_pool_free(blob); return ENG_NOMEM; }
    memcpy(blob->data, data, len);
    blob->len = len;
    blob->next = NULL;

    ENG_MUTEX_LOCK(&ch->mutex);
    for (;;) {
        if (ch->closed) {
            ENG_MUTEX_UNLOCK(&ch->mutex);
            eng_pool_free(blob->data);
            eng_pool_free(blob);
            return ENG_CLOSED_SEND;
        }
        if (ch->qlen < ch->slot
            || (ch->qlen == 0 && ch->waiting_receivers > 0)) {
            if (ch->tail) ch->tail->next = blob; else ch->head = blob;
            ch->tail = blob;
            ch->qlen++;
            ch->gen++;
            ENG_COND_BCAST(&ch->cond);
            eng_note_change();
            ENG_MUTEX_UNLOCK(&ch->mutex);
            return ENG_OK;
        }
        ch->waiting_senders++;
        ENG_COND_WAIT(&ch->cond, &ch->mutex);
        ch->waiting_senders--;
    }
}

/* eng_chan_receive: take the head value, waiting while the queue
 * is empty and the channel is open. On a closed, drained channel
 * returns ENG_OK with *out_data NULL (the Perl layer reads that as
 * undef). The caller frees *out_data. */
static int eng_chan_receive(pTHX_ const char *name, char **out_data, size_t *out_len)
{
    eng_chan_t *ch = eng_chan_find(name);
    if (!ch) return ENG_NOMEM;
    ENG_MUTEX_LOCK(&ch->mutex);
    for (;;) {
        if (ch->qlen > 0) {
            eng_blob_t *blob = ch->head;
            ch->head = blob->next;
            if (!ch->head) ch->tail = NULL;
            ch->qlen--;
            ch->gen++;
            *out_data = blob->data;
            *out_len = blob->len;
            eng_pool_free(blob);
            ENG_COND_BCAST(&ch->cond);
            eng_note_change();
            ENG_MUTEX_UNLOCK(&ch->mutex);
            return ENG_OK;
        }
        if (ch->closed) {
            *out_data = NULL;
            *out_len = 0;
            ENG_MUTEX_UNLOCK(&ch->mutex);
            return ENG_OK;
        }
        ch->waiting_receivers++;
        /* A waiting receiver can release a rendezvous sender. */
        ENG_COND_BCAST(&ch->cond);
        eng_note_change();
        ENG_COND_WAIT(&ch->cond, &ch->mutex);
        ch->waiting_receivers--;
    }
}

/* eng_chan_slot: set the dynamic queue size. Wakes every waiter so
 * blocked senders re-check against the new number at once. */
static int eng_chan_slot(pTHX_ const char *name, long slot)
{
    eng_chan_t *ch = eng_chan_find(name);
    if (!ch) return ENG_NOMEM;
    ENG_MUTEX_LOCK(&ch->mutex);
    ch->slot = slot;
    ch->gen++;
    ENG_COND_BCAST(&ch->cond);
    eng_note_change();
    ENG_MUTEX_UNLOCK(&ch->mutex);
    return ENG_OK;
}

/* eng_chan_close: close the channel and wake every waiter.
 * Receivers drain what is queued and then take the undef rule;
 * senders waiting or arriving later take ENG_CLOSED_SEND. */
static int eng_chan_close(const char *name)
{
    eng_chan_t *ch = eng_chan_find(name);
    if (!ch) return ENG_NOMEM;
    ENG_MUTEX_LOCK(&ch->mutex);
    if (ch->closed) {
        ENG_MUTEX_UNLOCK(&ch->mutex);
        return ENG_ALREADY;
    }
    ch->closed = 1;
    ch->gen++;
    ENG_COND_BCAST(&ch->cond);
    eng_note_change();
    ENG_MUTEX_UNLOCK(&ch->mutex);
    return ENG_OK;
}

/* ---- the interpreter-less allocator shield ----------------------
 * In XS code the plain allocator names are not plain: XSUB.h
 * defines malloc, calloc, realloc and free as PerlMem calls,
 * which dispatch through the CALLING THREAD'S interpreter - the
 * remapping the owner pool exists because of. A thread with no
 * interpreter therefore cannot allocate through those names at
 * all: the dispatch loads the memory-interface pointer through a
 * NULL context and the process dies (build 427, the sandbox leg:
 * the restructured sweeper's first collect-step malloc, faulting
 * in eng_sweeper_entry at the interface load). The old sweeper
 * survived only because the pool switched its thread onto the
 * main interpreter first - the switch Q rightly banned. So the
 * sweeper and its close run under this shield: the allocator
 * macros are saved and undefined for these functions alone and
 * restored after them, so their calls bind to the CRT allocator
 * the names promise. What they allocate lives and dies entirely
 * in the CRT heap: the collected names are made and freed on the
 * sweeper thread alone, and a sweeper-created channel node is
 * never freed by anyone, so no CRT allocation is ever returned
 * to an interpreter's pool. On a platform where the names are
 * not remapped the shield changes nothing. */
#pragma push_macro("malloc")
#pragma push_macro("calloc")
#pragma push_macro("realloc")
#pragma push_macro("free")
#undef malloc
#undef calloc
#undef realloc
#undef free

/* eng_chan_close_sweeper: close a channel from a thread that has
 * no interpreter (the context sweeper), under the shield above.
 * Nothing here may go through the owner pool: the pool's context
 * switch needs an interpreter on the calling thread, and the
 * sweeper has none (Q, PR 178). When the channel already exists -
 * the ordinary case, since a watcher creates it by receiving -
 * no allocation happens at all. A channel the sweeper must
 * create is born closed and is allocated with the CRT allocator:
 * registry nodes are never freed, so that allocation is never
 * returned to any interpreter's pool, and its name copy is made
 * the same way for the same reason. */
static void eng_chan_close_sweeper(const char *name)
{
    eng_chan_t *ch;
    eng_ensure_registry();
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    for (ch = eng_channels; ch; ch = ch->next) {
        if (strcmp(ch->name, name) == 0) break;
    }
    if (!ch) {
        ch = (eng_chan_t *)calloc(1, sizeof(eng_chan_t));
        if (ch) {
            size_t nl = strlen(name) + 1;
            ch->name = (char *)malloc(nl);
            if (!ch->name) {
                free(ch);
                ch = NULL;
            }
            else {
                memcpy(ch->name, name, nl);
                ENG_MUTEX_INIT(&ch->mutex);
                ENG_COND_INIT(&ch->cond);
                ch->closed = 1;
                ch->gen = 1;
                ch->next = eng_channels;
                eng_channels = ch;
            }
        }
        ENG_MUTEX_UNLOCK(&eng_registry_mutex);
        if (ch) eng_note_change();
        return;
    }
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    ENG_MUTEX_LOCK(&ch->mutex);
    if (!ch->closed) {
        ch->closed = 1;
        ch->gen++;
        ENG_COND_BCAST(&ch->cond);
        eng_note_change();
    }
    ENG_MUTEX_UNLOCK(&ch->mutex);
}

#pragma pop_macro("malloc")
#pragma pop_macro("calloc")
#pragma pop_macro("realloc")
#pragma pop_macro("free")

/* eng_chan_snapshot: read the state choose() reasons about, under
 * the channel's own lock: queue length, closed flag, generation,
 * and how many receivers and senders are waiting. */
static void eng_chan_snapshot(pTHX_ const char *name,
                              long *qlen, int *closed,
                              unsigned long *gen,
                              long *waiting_receivers,
                              long *waiting_senders,
                              long *slot)
{
    eng_chan_t *ch = eng_chan_find(name);
    if (!ch) {
        *qlen = 0; *closed = 0; *gen = 0;
        *waiting_receivers = 0; *waiting_senders = 0; *slot = 0;
        return;
    }
    ENG_MUTEX_LOCK(&ch->mutex);
    *qlen = ch->qlen;
    *closed = ch->closed;
    *gen = ch->gen;
    *waiting_receivers = ch->waiting_receivers;
    *waiting_senders = ch->waiting_senders;
    *slot = ch->slot;
    ENG_MUTEX_UNLOCK(&ch->mutex);
}

/* eng_chan_wait_change: wait until the channel's generation moves
 * past the given value or the timeout (milliseconds) passes.
 * Returns 1 when the generation changed, 0 on timeout. Choose uses
 * this to sleep across several channels in turn without burning
 * CPU; the wait is short and re-checks every case each round. */
static int eng_chan_wait_change(pTHX_ const char *name,
                                unsigned long gen, long timeout_ms)
{
    eng_chan_t *ch = eng_chan_find(name);
    int changed;
    if (!ch) return 0;
    ENG_MUTEX_LOCK(&ch->mutex);
    if (ch->gen == gen && timeout_ms > 0) {
#ifdef _WIN32
        SleepConditionVariableCS(&ch->cond, &ch->mutex, (DWORD)timeout_ms);
#else
        struct timespec ts;
        clock_gettime(CLOCK_REALTIME, &ts);
        ts.tv_sec += timeout_ms / 1000;
        ts.tv_nsec += (timeout_ms % 1000) * 1000000L;
        if (ts.tv_nsec >= 1000000000L) { ts.tv_sec++; ts.tv_nsec -= 1000000000L; }
        pthread_cond_timedwait(&ch->cond, &ch->mutex, &ts);
#endif
    }
    changed = (ch->gen != gen) ? 1 : 0;
    ENG_MUTEX_UNLOCK(&ch->mutex);
    return changed;
}

/* eng_chan_try_send / eng_chan_try_receive: the non-blocking
 * forms choose() fires with. ENG_WOULD_BLOCK (-4) means the
 * operation cannot complete right now; a try-receive on a closed,
 * drained channel succeeds with *out_data NULL, as receive does. */
#define ENG_WOULD_BLOCK  -4

static int eng_chan_try_send(pTHX_ const char *name, const char *data, size_t len)
{
    eng_chan_t *ch = eng_chan_find(name);
    eng_blob_t *blob;
    if (!ch) return ENG_NOMEM;
    ENG_MUTEX_LOCK(&ch->mutex);
    if (ch->closed) {
        ENG_MUTEX_UNLOCK(&ch->mutex);
        return ENG_CLOSED_SEND;
    }
    if (!(ch->qlen < ch->slot
          || (ch->qlen == 0 && ch->waiting_receivers > 0))) {
        ENG_MUTEX_UNLOCK(&ch->mutex);
        return ENG_WOULD_BLOCK;
    }
    blob = (eng_blob_t *)eng_pool_malloc(sizeof(eng_blob_t));
    if (!blob) { ENG_MUTEX_UNLOCK(&ch->mutex); return ENG_NOMEM; }
    blob->data = (char *)eng_pool_malloc(len ? len : 1);
    if (!blob->data) { eng_pool_free(blob); ENG_MUTEX_UNLOCK(&ch->mutex); return ENG_NOMEM; }
    memcpy(blob->data, data, len);
    blob->len = len;
    blob->next = NULL;
    if (ch->tail) ch->tail->next = blob; else ch->head = blob;
    ch->tail = blob;
    ch->qlen++;
    ch->gen++;
    ENG_COND_BCAST(&ch->cond);
    eng_note_change();
    ENG_MUTEX_UNLOCK(&ch->mutex);
    return ENG_OK;
}

static int eng_chan_try_receive(pTHX_ const char *name, char **out_data, size_t *out_len)
{
    eng_chan_t *ch = eng_chan_find(name);
    if (!ch) return ENG_NOMEM;
    ENG_MUTEX_LOCK(&ch->mutex);
    if (ch->qlen > 0) {
        eng_blob_t *blob = ch->head;
        ch->head = blob->next;
        if (!ch->head) ch->tail = NULL;
        ch->qlen--;
        ch->gen++;
        *out_data = blob->data;
        *out_len = blob->len;
        eng_pool_free(blob);
        ENG_COND_BCAST(&ch->cond);
        eng_note_change();
        ENG_MUTEX_UNLOCK(&ch->mutex);
        return ENG_OK;
    }
    if (ch->closed) {
        *out_data = NULL;
        *out_len = 0;
        ENG_MUTEX_UNLOCK(&ch->mutex);
        return ENG_OK;
    }
    ENG_MUTEX_UNLOCK(&ch->mutex);
    return ENG_WOULD_BLOCK;
}

/* eng_chan_recv_waiter: adjust a channel's waiting-receiver
 * count without blocking. While choose() waits it stands as a
 * waiting receiver on each of its receive-case channels, so a
 * rendezvous sender can hand its value into the queue and wake
 * the choose, exactly as it would for a blocked receive. */
static void eng_chan_recv_waiter(pTHX_ const char *name, long delta)
{
    eng_chan_t *ch = eng_chan_find(name);
    if (!ch) return;
    ENG_MUTEX_LOCK(&ch->mutex);
    ch->waiting_receivers += delta;
    if (ch->waiting_receivers < 0) ch->waiting_receivers = 0;
    ch->gen++;
    ENG_COND_BCAST(&ch->cond);
    eng_note_change();
    ENG_MUTEX_UNLOCK(&ch->mutex);
}

/* ---- waitgroup registry ------------------------------------------ *
 * Named counters in the WaitGroup shape: add and done move the
 * counter, wait blocks while it is above zero. The counter lives
 * in C for the same reason the channels do: routines on engine
 * threads mark done from their own interpreters. */

typedef struct eng_wg {
    char           *name;
    long            count;
    eng_mutex_t     mutex;
    eng_cond_t      cond;
    struct eng_wg  *next;
} eng_wg_t;

static eng_wg_t *eng_waitgroups = NULL;

#define ENG_NEGATIVE  -5

/* Find the waitgroup for a name, creating it on first use, in
 * eng_chan_find's restructured shape (the Q fix cycle's second
 * commission: this find carried the same allocation and unchecked
 * strdup under the registry lock). Creation happens outside the
 * lock, a failed duplication fails the lookup cleanly with
 * nothing linked, and a creator that loses the link race frees
 * its spare node and returns the node that won. */
static eng_wg_t *eng_wg_find(pTHX_ const char *name)
{
    eng_wg_t *wg;
    eng_ensure_registry();
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    for (wg = eng_waitgroups; wg; wg = wg->next) {
        if (strcmp(wg->name, name) == 0) {
            ENG_MUTEX_UNLOCK(&eng_registry_mutex);
            return wg;
        }
    }
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    wg = (eng_wg_t *)eng_pool_calloc(1, sizeof(eng_wg_t));
    if (!wg) return NULL;
    wg->name = eng_pool_strdup(name);
    if (!wg->name) {
        eng_pool_free(wg);
        return NULL;
    }
    wg->count = 0;
    ENG_MUTEX_INIT(&wg->mutex);
    ENG_COND_INIT(&wg->cond);
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    {
        eng_wg_t *existing;
        for (existing = eng_waitgroups; existing; existing = existing->next) {
            if (strcmp(existing->name, name) == 0) break;
        }
        if (existing) {
            ENG_MUTEX_UNLOCK(&eng_registry_mutex);
            eng_pool_free(wg->name);
            eng_pool_free(wg);
            return existing;
        }
    }
    wg->next = eng_waitgroups;
    eng_waitgroups = wg;
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    return wg;
}

/* eng_wg_add: move the counter by delta. A move that would take
 * it below zero is refused whole (the counter is unchanged) and
 * reported as ENG_NEGATIVE, so the caller dies at its own site. */
static int eng_wg_add(pTHX_ const char *name, long delta, long *new_count)
{
    eng_wg_t *wg = eng_wg_find(aTHX_ name);
    if (!wg) return ENG_NOMEM;
    ENG_MUTEX_LOCK(&wg->mutex);
    if (wg->count + delta < 0) {
        *new_count = wg->count;
        ENG_MUTEX_UNLOCK(&wg->mutex);
        return ENG_NEGATIVE;
    }
    wg->count += delta;
    *new_count = wg->count;
    if (wg->count == 0) ENG_COND_BCAST(&wg->cond);
    ENG_MUTEX_UNLOCK(&wg->mutex);
    return ENG_OK;
}

/* eng_wg_wait: block while the counter is above zero. */
static int eng_wg_wait(pTHX_ const char *name)
{
    eng_wg_t *wg = eng_wg_find(aTHX_ name);
    if (!wg) return ENG_NOMEM;
    ENG_MUTEX_LOCK(&wg->mutex);
    while (wg->count > 0) {
        ENG_COND_WAIT(&wg->cond, &wg->mutex);
    }
    ENG_MUTEX_UNLOCK(&wg->mutex);
    return ENG_OK;
}

/* ---- handle registry -------------------------------------------- *
 * Part B's engine half (R647): a process-wide table of open
 * streams, held as duplicated descriptors, so a handle value can
 * cross a channel as a token and be materialised in another
 * interpreter as the SAME stream (shared position, shared
 * connection). The registry holds CRT descriptors end to end -
 * on Windows the integer Perl's fileno returns is a descriptor
 * in the same C runtime this XS bundle links, and no translation
 * to an OS handle happens anywhere on this path. Tokens are
 * allocated under the registry mutex and never reused inside the
 * process. A token is consumed by materialise; drop is the exit
 * for a registration whose value never reached a receiver. */

typedef struct eng_handle {
    long                token;
    int                 fd;
    char               *class_name;
    char                mode_hint[4];
    struct eng_handle  *next;
} eng_handle_t;

static eng_handle_t *eng_handles = NULL;
static long          eng_next_handle_token = 0;

#define ENG_NOENT  -6
#define ENG_IOERR  -7   /* a descriptor operation failed */

static long eng_handle_register(pTHX_ int fd, const char *class_name, const char *mode_hint)
{
    eng_handle_t *h;
    int held;
    eng_ensure_registry();
#ifdef _WIN32
    held = _dup(fd);
#else
    held = dup(fd);
#endif
    if (held < 0) return ENG_IOERR;
    h = (eng_handle_t *)eng_pool_calloc(1, sizeof(eng_handle_t));
    if (!h) {
#ifdef _WIN32
        _close(held);
#else
        close(held);
#endif
        return ENG_NOMEM;
    }
    h->fd = held;
    h->class_name = eng_pool_strdup(class_name ? class_name : "");
    /* The register-time mode hint (Ryan's ruling): stored, and
     * used only by the Windows arm of materialise, which has no
     * descriptor-flag query; POSIX derives the mode and never
     * reads this. */
    strncpy(h->mode_hint, mode_hint ? mode_hint : "", sizeof(h->mode_hint) - 1);
    h->mode_hint[sizeof(h->mode_hint) - 1] = '\0';
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    h->token = ++eng_next_handle_token;
    h->next = eng_handles;
    eng_handles = h;
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    return h->token;
}

/* Removes the entry for token from the list (registry mutex held
 * by the caller) and returns it, or NULL. */
static eng_handle_t *eng_handle_take(long token)
{
    eng_handle_t **link = &eng_handles;
    while (*link) {
        if ((*link)->token == token) {
            eng_handle_t *h = *link;
            *link = h->next;
            return h;
        }
        link = &(*link)->next;
    }
    return NULL;
}

static int eng_handle_materialise(pTHX_ long token, int *fd_out,
    char *class_buf, size_t class_cap, char *mode_buf, size_t mode_cap)
{
    eng_handle_t *h;
    int fd;
    eng_ensure_registry();
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    h = eng_handle_take(token);
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    if (!h) return ENG_NOENT;
#ifdef _WIN32
    fd = _dup(h->fd);
#else
    fd = dup(h->fd);
#endif
    if (fd < 0) {
#ifdef _WIN32
        _close(h->fd);
#else
        close(h->fd);
#endif
        eng_pool_free(h->class_name);
        eng_pool_free(h);
        return ENG_IOERR;
    }
    if (class_buf && class_cap) {
        strncpy(class_buf, h->class_name ? h->class_name : "", class_cap - 1);
        class_buf[class_cap - 1] = '\0';
    }
    if (mode_buf && mode_cap) {
        /* The mode is derived from the held descriptor's flags at
         * this moment on POSIX (fcntl). The Windows CRT exposes
         * no public query for a descriptor's access mode, so the
         * Windows arm uses the mode hint stored at register time
         * (Ryan's ruling), falling back to read-write when the
         * hint is empty. */
#ifdef _WIN32
        strncpy(mode_buf,
            h->mode_hint[0] ? h->mode_hint : "rw", mode_cap - 1);
#else
        int flags = fcntl(h->fd, F_GETFL);
        const char *m = "rw";
        if (flags >= 0) {
            switch (flags & O_ACCMODE) {
                case O_RDONLY: m = "r";  break;
                case O_WRONLY: m = "w";  break;
                default:       m = "rw"; break;
            }
        }
        strncpy(mode_buf, m, mode_cap - 1);
#endif
        mode_buf[mode_cap - 1] = '\0';
    }
#ifdef _WIN32
    _close(h->fd);
#else
    close(h->fd);
#endif
    eng_pool_free(h->class_name);
    eng_pool_free(h);
    *fd_out = fd;
    return ENG_OK;
}

static int eng_handle_drop(pTHX_ long token)
{
    eng_handle_t *h;
    eng_ensure_registry();
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    h = eng_handle_take(token);
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    if (!h) return ENG_NOENT;
#ifdef _WIN32
    _close(h->fd);
#else
    close(h->fd);
#endif
    eng_pool_free(h->class_name);
    eng_pool_free(h);
    return ENG_OK;
}

static long eng_handle_count(pTHX)
{
    eng_handle_t *h;
    long n = 0;
    eng_ensure_registry();
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    for (h = eng_handles; h; h = h->next) n++;
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    return n;
}

/* ---- context registry ------------------------------------------- *
 * Named contexts (section 5D): each entry carries its parent
 * link, its own cancelled flag and cause, its own deadline, a
 * detached flag (without_cancel), and its request-scoped values
 * as frozen bytes. Done-ness is COMPUTED on read by walking the
 * chain: the nearest node that is cancelled or past its deadline
 * decides the reason, and a detached node stops the walk for
 * cancellation and deadline (never for values). A sweeper thread
 * closes the done channel ('<name>:done') of every context whose
 * computed state turns done, so channel watchers and choose cases
 * on the done channel fire for cancels, parent cascades and
 * deadlines alike. */

typedef struct eng_kv {
    char           *key;
    char           *data;
    size_t          len;
    struct eng_kv  *next;
} eng_kv_t;

typedef struct eng_ctx {
    char            *name;
    char            *parent;
    int              detached;
    int              cancelled;
    char            *cause;
    double           deadline;   /* epoch seconds, 0 = none */
    int              signalled;  /* done channel already closed */
    eng_kv_t        *values;
    struct eng_ctx  *next;
} eng_ctx_t;

static eng_ctx_t  *eng_contexts = NULL;
static eng_mutex_t eng_ctx_mutex;
static int         eng_ctx_ready = 0;
static int         eng_sweeper_started = 0;

static double eng_now_epoch(void)
{
#ifdef _WIN32
    FILETIME ft;
    ULARGE_INTEGER uli;
    GetSystemTimeAsFileTime(&ft);
    uli.LowPart = ft.dwLowDateTime;
    uli.HighPart = ft.dwHighDateTime;
    return (double)(uli.QuadPart / 10000000ULL - 11644473600ULL)
         + (double)(uli.QuadPart % 10000000ULL) / 10000000.0;
#else
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec / 1000000000.0;
#endif
}

static void eng_ctx_init(void)
{
    ENG_MUTEX_INIT(&eng_ctx_mutex);
    eng_ctx_ready = 1;
}

#ifdef _WIN32
static INIT_ONCE eng_ctx_once = INIT_ONCE_STATIC_INIT;
static BOOL CALLBACK eng_ctx_init_once(PINIT_ONCE once, PVOID param, PVOID *context)
{
    (void)once; (void)param; (void)context;
    eng_ctx_init();
    return TRUE;
}
#else
static pthread_once_t eng_ctx_once = PTHREAD_ONCE_INIT;
#endif

static void eng_ctx_ensure(void)
{
#ifdef _WIN32
    InitOnceExecuteOnce(&eng_ctx_once, eng_ctx_init_once, NULL, NULL);
#else
    pthread_once(&eng_ctx_once, eng_ctx_init);
#endif
}

/* Caller holds eng_ctx_mutex. */
static eng_ctx_t *eng_ctx_find_locked(const char *name)
{
    eng_ctx_t *ctx;
    for (ctx = eng_contexts; ctx; ctx = ctx->next) {
        if (strcmp(ctx->name, name) == 0) return ctx;
    }
    return NULL;
}

/* Caller holds eng_ctx_mutex. Creates the entry when missing. */
static eng_ctx_t *eng_ctx_get_locked(const char *name)
{
    eng_ctx_t *ctx = eng_ctx_find_locked(name);
    if (ctx) return ctx;
    ctx = (eng_ctx_t *)eng_pool_calloc(1, sizeof(eng_ctx_t));
    if (!ctx) return NULL;
    ctx->name = eng_pool_strdup(name);
    ctx->next = eng_contexts;
    eng_contexts = ctx;
    return ctx;
}

/* Compute a context's state by walking its chain. Caller holds
 * eng_ctx_mutex. Returns 0 when live, 1 for cancelled, 2 for
 * deadline; *cause_out points at the deciding node's cause (or
 * the deadline reason) when done; *deadline_out and *has_deadline
 * carry the effective (earliest) deadline over the walk. */
static int eng_ctx_compute_locked(eng_ctx_t *start, double now,
                                  const char **cause_out,
                                  double *deadline_out,
                                  int *has_deadline)
{
    eng_ctx_t *node = start;
    double best = 0;
    int has = 0;
    int guard = 0;
    *cause_out = NULL;
    while (node && guard++ < 10000) {
        if (node->deadline > 0 && (!has || node->deadline < best)) {
            best = node->deadline;
            has = 1;
        }
        if (node->cancelled) {
            *cause_out = node->cause;
            *deadline_out = best;
            *has_deadline = has;
            return 1;
        }
        if (node->deadline > 0 && now >= node->deadline) {
            *cause_out = "context deadline exceeded";
            *deadline_out = best;
            *has_deadline = has;
            return 2;
        }
        if (node->detached) break;
        node = node->parent ? eng_ctx_find_locked(node->parent) : NULL;
    }
    *deadline_out = best;
    *has_deadline = has;
    return 0;
}

static void *eng_sweeper_entry(void *unused);
#ifdef _WIN32
static DWORD WINAPI eng_sweeper_entry_win(void *unused)
{
    eng_sweeper_entry(unused);
    return 0;
}
#endif

static void eng_sweeper_start(void)
{
    /* The started flag is check-and-set under the context mutex:
     * two first creators arriving together must not each start a
     * sweeper (the same lazy-init shape as the ensure functions). */
    eng_ctx_ensure();
    ENG_MUTEX_LOCK(&eng_ctx_mutex);
    if (eng_sweeper_started) {
        ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
        return;
    }
    eng_sweeper_started = 1;
    ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
#ifdef _WIN32
    {
        HANDLE h = CreateThread(NULL, 0, eng_sweeper_entry_win, NULL, 0, NULL);
        if (h) CloseHandle(h);
    }
#else
    {
        pthread_t tid;
        if (pthread_create(&tid, NULL, eng_sweeper_entry, NULL) == 0) {
            pthread_detach(tid);
        }
    }
#endif
}

/* The sweeper: every 50 ms, close the done channel of every
 * context whose computed state has turned done and has not been
 * signalled yet. It runs on raw C state only (no interpreter),
 * for the life of the process. The closes happen OUTSIDE the
 * context mutex: the names of the newly done contexts are
 * collected under the lock (and marked signalled there, so no
 * other round re-collects them), the lock is released, and only
 * then are the channels closed, through the sweeper's own close,
 * which never touches the owner pool this interpreter-less thread
 * cannot use (Q, PR 178). The collected names are CRT-allocator
 * copies under the interpreter-less shield (see
 * eng_chan_close_sweeper), made and freed on this thread alone.
 * A name that cannot be collected stays unsignalled and is
 * retried next round. */
#pragma push_macro("malloc")
#pragma push_macro("calloc")
#pragma push_macro("realloc")
#pragma push_macro("free")
#undef malloc
#undef calloc
#undef realloc
#undef free
static void *eng_sweeper_entry(void *unused)
{
    (void)unused;
    for (;;) {
        eng_ctx_t *ctx;
        char **due = NULL;
        size_t due_count = 0;
        size_t due_cap = 0;
        size_t i;
#ifdef _WIN32
        Sleep(50);
#else
        struct timespec pause_ts;
        pause_ts.tv_sec = 0;
        pause_ts.tv_nsec = 50000000L;
        nanosleep(&pause_ts, NULL);
#endif
        ENG_MUTEX_LOCK(&eng_ctx_mutex);
        for (ctx = eng_contexts; ctx; ctx = ctx->next) {
            const char *cause = NULL;
            double dl = 0;
            int has = 0;
            int state;
            if (ctx->signalled) continue;
            state = eng_ctx_compute_locked(ctx, eng_now_epoch(),
                                            &cause, &dl, &has);
            if (state != 0) {
                char done_name[1024];
                size_t nl = strlen(ctx->name);
                if (nl + 6 < sizeof(done_name)) {
                    char *copy;
                    memcpy(done_name, ctx->name, nl);
                    memcpy(done_name + nl, ":done", 6);
                    copy = (char *)malloc(nl + 6);
                    if (!copy) continue;
                    memcpy(copy, done_name, nl + 6);
                    if (due_count == due_cap) {
                        size_t new_cap = due_cap ? due_cap * 2 : 8;
                        char **grown = (char **)realloc(due, new_cap * sizeof(char *));
                        if (!grown) {
                            free(copy);
                            continue;
                        }
                        due = grown;
                        due_cap = new_cap;
                    }
                    due[due_count++] = copy;
                    ctx->signalled = 1;
                }
            }
        }
        ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
        for (i = 0; i < due_count; i++) {
            eng_chan_close_sweeper(due[i]);
            free(due[i]);
        }
        free(due);
    }
    return NULL;
}

#pragma pop_macro("malloc")
#pragma pop_macro("calloc")
#pragma pop_macro("realloc")
#pragma pop_macro("free")

/* eng_ctx_create: register a context. parent may be NULL.
 * Returns 0 on success. Starts the sweeper on first use. */
static int eng_ctx_create(pTHX_ const char *name, const char *parent,
                          int detached, double deadline)
{
    eng_ctx_t *ctx;
    eng_ctx_ensure();
    ENG_MUTEX_LOCK(&eng_ctx_mutex);
    ctx = eng_ctx_get_locked(name);
    if (!ctx) {
        ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
        return ENG_NOMEM;
    }
    eng_pool_free(ctx->parent);
    ctx->parent = parent ? eng_pool_strdup(parent) : NULL;
    ctx->detached = detached;
    if (deadline > 0) ctx->deadline = deadline;
    ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
    eng_sweeper_start();
    return ENG_OK;
}

/* eng_ctx_cancel: mark a context cancelled with a cause. The
 * first cancel wins; a later cancel changes nothing. */
static int eng_ctx_cancel(pTHX_ const char *name, const char *cause)
{
    eng_ctx_t *ctx;
    eng_ctx_ensure();
    ENG_MUTEX_LOCK(&eng_ctx_mutex);
    ctx = eng_ctx_get_locked(name);
    if (!ctx) {
        ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
        return ENG_NOMEM;
    }
    if (!ctx->cancelled) {
        ctx->cancelled = 1;
        eng_pool_free(ctx->cause);
        ctx->cause = eng_pool_strdup(cause ? cause : "context cancelled");
    }
    ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
    return ENG_OK;
}

/* eng_ctx_err: the computed state of a context: 0 live, 1
 * cancelled, 2 deadline. *cause_out is a copy the caller frees
 * (NULL when live or when no cause is recorded). *deadline_out
 * and *has_deadline give the effective deadline. */
static int eng_ctx_err(pTHX_ const char *name, char **cause_out,
                       double *deadline_out, int *has_deadline)
{
    eng_ctx_t *ctx;
    const char *cause = NULL;
    int state;
    eng_ctx_ensure();
    *cause_out = NULL;
    ENG_MUTEX_LOCK(&eng_ctx_mutex);
    ctx = eng_ctx_get_locked(name);
    if (!ctx) {
        ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
        return ENG_NOMEM;
    }
    state = eng_ctx_compute_locked(ctx, eng_now_epoch(), &cause,
                                    deadline_out, has_deadline);
    if (state != 0 && cause) *cause_out = eng_pool_strdup(cause);
    ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
    return state;
}

/* eng_ctx_set: store a frozen value under a key on one context. */
static int eng_ctx_set(pTHX_ const char *name, const char *key,
                       const char *data, size_t len)
{
    eng_ctx_t *ctx;
    eng_kv_t *kv;
    eng_ctx_ensure();
    ENG_MUTEX_LOCK(&eng_ctx_mutex);
    ctx = eng_ctx_get_locked(name);
    if (!ctx) {
        ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
        return ENG_NOMEM;
    }
    for (kv = ctx->values; kv; kv = kv->next) {
        if (strcmp(kv->key, key) == 0) break;
    }
    if (!kv) {
        kv = (eng_kv_t *)eng_pool_calloc(1, sizeof(eng_kv_t));
        if (!kv) {
            ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
            return ENG_NOMEM;
        }
        kv->key = eng_pool_strdup(key);
        kv->next = ctx->values;
        ctx->values = kv;
    }
    eng_pool_free(kv->data);
    kv->data = (char *)eng_pool_malloc(len ? len : 1);
    if (!kv->data) {
        ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
        return ENG_NOMEM;
    }
    memcpy(kv->data, data, len);
    kv->len = len;
    ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
    return ENG_OK;
}

/* eng_ctx_get: read a value by walking the derivation chain,
 * nearest first; values walk through detached links. Returns 1
 * and a copy (caller frees) when found, 0 when absent. */
static int eng_ctx_get(pTHX_ const char *name, const char *key,
                       char **out_data, size_t *out_len)
{
    eng_ctx_t *node;
    int guard = 0;
    eng_ctx_ensure();
    ENG_MUTEX_LOCK(&eng_ctx_mutex);
    node = eng_ctx_get_locked(name);
    while (node && guard++ < 10000) {
        eng_kv_t *kv;
        for (kv = node->values; kv; kv = kv->next) {
            if (strcmp(kv->key, key) == 0) {
                *out_data = (char *)eng_pool_malloc(kv->len ? kv->len : 1);
                if (!*out_data) {
                    ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
                    return ENG_NOMEM;
                }
                memcpy(*out_data, kv->data, kv->len);
                *out_len = kv->len;
                ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
                return 1;
            }
        }
        node = node->parent ? eng_ctx_find_locked(node->parent) : NULL;
    }
    ENG_MUTEX_UNLOCK(&eng_ctx_mutex);
    return 0;
}

/* ---- engine threads ---------------------------------------------- *
 * Each finite routine runs on an engine thread carrying a cloned
 * interpreter. The callback is handed over per call, never through
 * a shared slot: the spawning interpreter stores the code reference
 * in the package hash %Developer::Dashboard::GoRoutine::_ENG_CB_POOL
 * under a fresh key (eng_handoff_next), clones, and deletes its own
 * entry; the clone carries the pool with it, and the worker takes
 * out the entry named by its own record's key. The shape this
 * replaces - one package scalar, _ENG_CB, written outside any lock
 * before the clone - let two spawns in flight together deliver
 * each other's callback wherever the clone's storage for that
 * scalar is shared with the spawner's (Q, PR 178; Faye's t/1033
 * callback pin is the contract). */

typedef struct eng_routine {
    eng_thread_t          thread;
    PerlInterpreter      *interp;
    unsigned long         handoff_key;
    int                   joined;
    int                   finished;
    struct eng_routine   *next;
} eng_routine_t;

static unsigned long eng_handoff_seq = 0;

/* The next handoff key. Keys are process-wide and never reused,
 * so two spawns can never name the same pool slot, from whichever
 * interpreter they were fired. */
static unsigned long eng_handoff_next(void)
{
    unsigned long key;
    eng_ensure_registry();
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    key = ++eng_handoff_seq;
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    return key;
}

static eng_routine_t   *eng_routines = NULL;
/* eng_main_interp, the engine's owner, is defined with the
 * transport owner pool near the top of this file. */

/* ENG_ON_MAIN_INTERP: whether the calling interpreter is the one
 * that started the engine. Under multiplicity it compares the
 * caller's interpreter against the recorded main one; without
 * multiplicity there is exactly one interpreter, so it is always
 * the main one and the test is trivially true. */
#ifdef MULTIPLICITY
#define ENG_ON_MAIN_INTERP (eng_main_interp && aTHX == eng_main_interp)
#else
#define ENG_ON_MAIN_INTERP 1
#endif

#ifdef _WIN32
static DWORD WINAPI eng_worker_entry(void *arg)
#else
static void *eng_worker_entry(void *arg)
#endif
{
    eng_routine_t *self = (eng_routine_t *)arg;
    PerlInterpreter *interp = self->interp;
    /* The context switch lives in the threads-only machinery: on
     * a context-free perl PERL_SET_CONTEXT expands to a body that
     * names a symbol its libperl does not define, and this entry
     * point only ever runs on an engine thread. */
#ifdef USE_ITHREADS
    PERL_SET_CONTEXT(interp);
#endif
    {
        dTHXa(interp);
        /* This call's own callback, taken out of the clone's
         * handoff pool under this record's key; the entry is
         * deleted here so the clone's pool holds nothing stale. */
        SV *cb = NULL;
        {
            char keybuf[32];
            HV *pool = get_hv("Developer::Dashboard::GoRoutine::_ENG_CB_POOL", 0);
            snprintf(keybuf, sizeof(keybuf), "%lu", self->handoff_key);
            if (pool) {
                SV **found = hv_fetch(pool, keybuf, (I32)strlen(keybuf), 0);
                if (found && *found) cb = newSVsv(*found);
                hv_delete(pool, keybuf, (I32)strlen(keybuf), G_DISCARD);
            }
        }
        SV *worker_flag = get_sv("Developer::Dashboard::GoRoutine::_ENG_WORKER", GV_ADD);
        sv_setiv(worker_flag, 1);
        /* A worker never runs END blocks: they belong to the main
         * interpreter's shutdown, and the module's END drain would
         * pump the clone's copied routine table. */
        PL_exit_flags &= ~PERL_EXIT_DESTRUCT_END;
        /* The callback runs under call_pv with G_EVAL: the eval
         * installs its own jump buffer, established by Perl's own
         * code on this thread, so a death inside the callback
         * lands there. This layer must not push a jump buffer of
         * its own: the JMPENV macros are core-internal, and on
         * Windows they expand through PerlProc_setjmp, a symbol
         * an XS link cannot resolve (gate 349, Windows legs). */
        {
            dSP;
            ENTER;
            SAVETMPS;
            PUSHMARK(SP);
            XPUSHs(cb ? sv_2mortal(cb) : &PL_sv_undef);
            PUTBACK;
            call_pv("Developer::Dashboard::GoRoutine::_ev_invoke_callback",
                    G_DISCARD | G_EVAL);
            FREETMPS;
            LEAVE;
        }
        /* Mark this routine finished BEFORE teardown: wait_all
         * services the dispatch while routines are active and
         * joins only once none are, so finished must be distinct
         * from joined - and a worker that dies inside
         * perl_destruct must already have marked it, or the
         * record waits forever with its callback long complete.
         * Joining still waits on the thread handle itself, so
         * joiners observe the thread's actual exit, teardown
         * included. */
        /* The record is this worker's own (it arrived as the
         * thread argument), so the mark is direct: it no longer
         * depends on the record having been linked into the list
         * before the callback completed. */
        ENG_MUTEX_LOCK(&eng_registry_mutex);
        self->finished = 1;
        ENG_MUTEX_UNLOCK(&eng_registry_mutex);
        perl_destruct(interp);
        perl_free(interp);
    }
#ifdef _WIN32
    return 0;
#else
    return NULL;
#endif
}

/* Retire a clone that will never run: destruct and free it on
 * the caller's thread, with the caller's context restored after.
 * A clone that is simply dropped leaks its whole pool, and a
 * routine record linked for a thread that never started leaves
 * every waiter (wait_all, the G6 completion count) waiting
 * forever - the hang half of build 371. */
static void eng_retire_clone(pTHX_ PerlInterpreter *clone)
{
    /* Both context switches sit under the threads guard, for the
     * same reason as eng_worker_entry's, and the restore names
     * the caller's saved context rather than bare aTHX - the
     * pool's own save-and-restore idiom (eng_pool_enter and
     * eng_pool_leave above) - because where aTHX expands to
     * nothing the call would receive no expression at all. What
     * stays outside the guard (dTHXa, perl_destruct, perl_free)
     * compiles and is correct on a context-free perl. */
#ifdef USE_ITHREADS
    PerlInterpreter *mine = PERL_GET_CONTEXT;
    PERL_SET_CONTEXT(clone);
#endif
    {
        dTHXa(clone);
        /* A retired clone never runs END blocks, for the same
         * reason a worker does not. */
        PL_exit_flags &= ~PERL_EXIT_DESTRUCT_END;
        perl_destruct(clone);
    }
    perl_free(clone);
#ifdef USE_ITHREADS
    PERL_SET_CONTEXT(mine);
#endif
}

/* eng_go: clone the calling interpreter and run the callback on a
 * new engine thread. Returns 0 on success, -1 when this perl has
 * no interpreter threads, when the record cannot be allocated, or
 * when the thread cannot be created; on every failure path the
 * clone is retired and nothing is left linked or waiting. The
 * callback itself never travels through C: the XS caller has
 * stored it in the handoff pool under handoff_key (see _eng_go in
 * the XS), the clone carries the pool, and the worker takes its
 * own entry out under the key this record carries. The record is
 * the thread argument, so the worker marks its own record when
 * the callback completes. */
static int eng_go(pTHX_ unsigned long handoff_key)
{
#ifdef USE_ITHREADS
    PerlInterpreter *me = aTHX;
    PerlInterpreter *clone;
    eng_routine_t *rec;
    eng_ensure_registry();
    if (!eng_main_interp) eng_main_interp = aTHX;
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    /* The clone must own every SV it will ever free. With
     * CLONEf_KEEP_PTR_TABLE the clone keeps the pointer table
     * that aliases the parent's SVs, and storage reached through
     * it is the parent pool's: when the worker's perl_destruct
     * frees it, the free lands in the wrong pool (on Windows each
     * clone carries its own PerlHost pool, so the allocator names
     * it: "Free to wrong pool" at the channel receive, for plain
     * scalars as much as for anything richer - ladder rung 1,
     * 6 Dec 2026). Without the flag, perl_clone retires the table
     * itself when the clone is made and the worker holds only its
     * own copies; the one crossing between interpreters is the
     * channel registry's C blobs, materialised fresh by whichever
     * interpreter receives them. */
    clone = perl_clone(me, CLONEf_CLONE_HOST);
    /* This perl's perl_clone leaves the calling context pointing
     * at the clone; restore the caller's interpreter explicitly,
     * or every later call in this thread runs against the clone's
     * stacks. */
    PERL_SET_CONTEXT(me);
    /* Item 93: cloning ran every loaded module's clone hook in
     * this interpreter, and the XS JSON encoder's hook zeroes the
     * process-wide statics its boolean recognition compares
     * against (the boolean class stash pointer and the two
     * singleton pointers, written once at that module's boot).
     * The encoder's boolean tests read the raw static, so from
     * this clone onward no blessed boolean would be recognised
     * in the spawning interpreter - the injury under item 91.
     * Re-run that module's boot registration here, in the
     * spawning interpreter, so the statics name its stash again;
     * the bootstrap CV is the one DynaLoader installed at load,
     * and the guard is its presence in this interpreter, so a
     * process that never loaded the module pays nothing. The
     * redefinition warnings the re-registration would raise are
     * silenced for the call: re-registering the same XSUBs is the
     * point, not a mistake to report. The known limit stands and
     * is pinned as such: the statics are one pointer set for the
     * whole process, so this restores the spawning interpreter;
     * a clone's own interpreter still cannot encode blessed
     * booleans, and the complete fix is per-interpreter state in
     * the encoder itself. One cost rides with the repair: the
     * module's boot allocates a fresh internal string SV each
     * time it runs and drops the previous pointer, so each spawn
     * from a loaded interpreter leaks that one small SV - bounded
     * by spawn count, and the price of the registration being
     * re-runnable at all. */
    {
        CV *eng_boot_cv = get_cv("JSON::XS::bootstrap", 0);
        if (eng_boot_cv) {
        /* The saved variable takes the field's own type through
         * __typeof__: cop_warnings is STRLEN * on some Perls and
         * char * on others (5.40 among them), and naming either
         * type here breaks the build on the other. */
        __typeof__(PL_curcop->cop_warnings) eng_saved_warnings =
            PL_curcop->cop_warnings;
        PL_curcop->cop_warnings = pWARN_NONE;
        /* The call runs under an eval on purpose: a failure in
         * the re-registration must never unwind through eng_go,
         * whose caller holds the registry mutex and the spawn
         * bookkeeping - the repair failing leaves the encoder
         * state exactly as the clone left it, no worse. The
         * stack is set up explicitly (a fresh mark, no
         * arguments, exactly the shape of a bare Perl-level call
         * to the same CV): calling through call_pv from inside
         * this XSUB's frame leaves the argument stack holding
         * the go callback, and the boot function's version check
         * reads that stack and dies on it. */
        {
            dSP;
            ENTER;
            SAVETMPS;
            PUSHMARK(SP);
            call_sv((SV *)eng_boot_cv, G_VOID | G_EVAL);
            if (SvTRUE(ERRSV))
                sv_setsv(ERRSV, &PL_sv_undef);
            FREETMPS;
            LEAVE;
        }
        PL_curcop->cop_warnings = eng_saved_warnings;
        }
    }
    rec = (eng_routine_t *)eng_pool_malloc(sizeof(eng_routine_t));
    if (!rec) {
        ENG_MUTEX_UNLOCK(&eng_registry_mutex);
        eng_retire_clone(aTHX_ clone);
        return -1;
    }
    rec->interp = clone;
    rec->handoff_key = handoff_key;
    rec->joined = 0;
    rec->finished = 0;
#ifdef _WIN32
    rec->thread = CreateThread(NULL, 0, eng_worker_entry, rec, 0, NULL);
    if (!rec->thread) {
        ENG_MUTEX_UNLOCK(&eng_registry_mutex);
        eng_retire_clone(aTHX_ clone);
        eng_pool_free(rec);
        return -1;
    }
#else
    if (pthread_create(&rec->thread, NULL, eng_worker_entry, rec) != 0) {
        ENG_MUTEX_UNLOCK(&eng_registry_mutex);
        eng_retire_clone(aTHX_ clone);
        eng_pool_free(rec);
        return -1;
    }
#endif
    rec->next = eng_routines;
    eng_routines = rec;
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    return 0;
#else
    return -1;
#endif
}

/* eng_join_all: join every engine thread not yet joined. Called
 * from the main interpreter only; a worker asking to join would
 * deadlock on itself, so from any other interpreter it returns at
 * once. Returns the number of threads joined by this call. The
 * list is traversed and the joined flags are written only under
 * the registry mutex (Q, PR 178: the old shape walked a snapshot
 * taken before the lock was released and wrote the flags outside
 * it, racing eng_go's prepends). Each thread is JOINED outside
 * the lock - the worker's exit path takes the registry mutex to
 * mark itself finished, so holding it across a join would
 * deadlock - and the loop re-scans from the head after every
 * join, so a routine spawned while this call was joining is
 * joined by it too. Records are never freed, so a record found
 * under the lock stays valid across the join. */
static long eng_join_all(pTHX)
{
    long joined = 0;
    if (!ENG_ON_MAIN_INTERP) return 0;
    eng_ensure_registry();
    for (;;) {
        eng_routine_t *rec;
        ENG_MUTEX_LOCK(&eng_registry_mutex);
        for (rec = eng_routines; rec; rec = rec->next) {
            if (!rec->joined) break;
        }
        ENG_MUTEX_UNLOCK(&eng_registry_mutex);
        if (!rec) break;
#ifdef _WIN32
        WaitForSingleObject(rec->thread, INFINITE);
        CloseHandle(rec->thread);
#else
        pthread_join(rec->thread, NULL);
#endif
        ENG_MUTEX_LOCK(&eng_registry_mutex);
        rec->joined = 1;
        ENG_MUTEX_UNLOCK(&eng_registry_mutex);
        joined++;
    }
    return joined;
}

/* eng_active: how many engine threads have started and not yet
 * finished (callback complete; teardown may still be running on
 * the worker thread, and join waits on the handle). Distinct from
 * eng_running, which counts unjoined threads. */
static long eng_active(pTHX)
{
    eng_routine_t *rec;
    long n = 0;
    if (!ENG_ON_MAIN_INTERP) return 0;
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    for (rec = eng_routines; rec; rec = rec->next) {
        if (!rec->finished) n++;
    }
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    return n;
}

/* eng_running: how many engine threads are still unjoined. The
 * walk holds the registry mutex throughout, eng_active's shape:
 * the list is prepended by eng_go and the joined flags are
 * written by eng_join_all, both under that mutex (Q, PR 178:
 * this walk used to take no lock at all). */
static long eng_running(pTHX)
{
    eng_routine_t *rec;
    long n = 0;
    if (!ENG_ON_MAIN_INTERP) return 0;
    eng_ensure_registry();
    ENG_MUTEX_LOCK(&eng_registry_mutex);
    for (rec = eng_routines; rec; rec = rec->next) {
        if (!rec->joined) n++;
    }
    ENG_MUTEX_UNLOCK(&eng_registry_mutex);
    return n;
}

#endif /* GOROUTINE_ENGINE_H */
