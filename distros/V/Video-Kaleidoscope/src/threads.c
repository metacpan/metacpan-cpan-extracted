#include "kaleid/threads.h"
#include "kaleid/config.h"

#include <limits.h>

#if defined(_WIN32)
#include <windows.h>
typedef CRITICAL_SECTION held_lock;
typedef HANDLE one_thread;
#define LOCK_MADE(l)   InitializeCriticalSection(l)
#define LOCK_TAKEN(l)  EnterCriticalSection(l)
#define LOCK_GIVEN(l)  LeaveCriticalSection(l)
#define LOCK_ENDED(l)  DeleteCriticalSection(l)
#define THREADS 1
#elif defined(KALEID_HAVE_PTHREAD)
#include <pthread.h>
#include <unistd.h>
typedef pthread_mutex_t held_lock;
typedef pthread_t one_thread;
#define LOCK_MADE(l)   (void)pthread_mutex_init((l), NULL)
#define LOCK_TAKEN(l)  (void)pthread_mutex_lock(l)
#define LOCK_GIVEN(l)  (void)pthread_mutex_unlock(l)
#define LOCK_ENDED(l)  (void)pthread_mutex_destroy(l)
#define THREADS 1
#else
typedef int held_lock;
typedef int one_thread;
#define LOCK_MADE(l)   (void)(l)
#define LOCK_TAKEN(l)  (void)(l)
#define LOCK_GIVEN(l)  (void)(l)
#define LOCK_ENDED(l)  (void)(l)
#define THREADS 0
#endif

/* What the threads of one sharing have between them. */
typedef struct {
    kaleid_rows work;
    void       *with;
    uint32_t    rows, next, each;
    uint32_t    failed_at;
    int         code;
    held_lock   lock;
} sharing;

static unsigned refused_after = UINT_MAX;
static unsigned started_last  = 0;

void kaleid_threads_refused(unsigned after)
{
    refused_after = after;
}

unsigned kaleid_threads_started(void)
{
    return started_last;
}

/* The rows a thread does next, until none is left. */
static void shared_out(sharing *s)
{
    for (;;) {
        uint32_t from, to;
        int code;

        LOCK_TAKEN(&s->lock);
        from     = s->next;
        to       = s->rows - from < s->each ? s->rows : from + s->each;
        s->next  = to;
        LOCK_GIVEN(&s->lock);
        if (from == to)
            return;
        code = (s->work)(s->with, from, to);
        LOCK_TAKEN(&s->lock);
        if (code != KALEID_OK && from < s->failed_at) {
            s->failed_at = from;
            s->code      = code;
        }
        LOCK_GIVEN(&s->lock);
    }
}

#if defined(_WIN32)

static DWORD WINAPI thread_run(LPVOID with)
{
    shared_out((sharing *)with);
    return 0;
}

static int thread_started(one_thread *t, sharing *s)
{
    *t = CreateThread(NULL, 0, thread_run, s, 0, NULL);
    return *t != NULL;
}

static void thread_joined(one_thread t)
{
    (void)WaitForSingleObject(t, INFINITE);
    (void)CloseHandle(t);
}

unsigned kaleid_threads_here(void)
{
    SYSTEM_INFO about;

    GetSystemInfo(&about);
    return about.dwNumberOfProcessors ? (unsigned)about.dwNumberOfProcessors : 1;
}

#elif defined(KALEID_HAVE_PTHREAD)

static void *thread_run(void *with)
{
    shared_out((sharing *)with);
    return NULL;
}

static int thread_started(one_thread *t, sharing *s)
{
    return pthread_create(t, NULL, thread_run, s) == 0;
}

static void thread_joined(one_thread t)
{
    (void)pthread_join(t, NULL);
}

unsigned kaleid_threads_here(void)
{
    long count = 1;

#ifdef _SC_NPROCESSORS_ONLN
    count = sysconf(_SC_NPROCESSORS_ONLN);
#endif
    return count > 1 ? (unsigned)count : 1;
}

#else

static int thread_started(one_thread *t, sharing *s)
{
    (void)t;
    (void)s;
    return 0;
}

static void thread_joined(one_thread t)
{
    (void)t;
}

unsigned kaleid_threads_here(void)
{
    return 1;
}

#endif

int kaleid_rows_shared(unsigned threads, uint32_t rows, kaleid_rows work, void *with)
{
    one_thread other[KALEID_THREADS_MOST];
    sharing s;
    unsigned n, started = 0;

    started_last = 0;
    if (!work)
        return KALEID_E_ARGUMENT;
    if (threads > KALEID_THREADS_MOST)
        threads = KALEID_THREADS_MOST;
    if (threads > rows)
        threads = rows;
    s.work      = work;
    s.with      = with;
    s.rows      = rows;
    s.next      = 0;
    s.failed_at = UINT32_MAX;
    s.code      = KALEID_OK;
    /* A few rows at a time, so that a thread whose rows are slow to work
     * out does not leave the others with nothing to do. */
    s.each = threads ? rows / (8 * threads) + 1 : 1;
    LOCK_MADE(&s.lock);
    /* The caller's thread is one of them. One that cannot be started is
     * done without: the rows it would have done are done by the rest. */
    for (n = 1; n < threads * THREADS; n++) {
        if (started >= refused_after || !thread_started(&other[started], &s))
            break;
        started++;
    }
    shared_out(&s);
    for (n = 0; n < started; n++)
        thread_joined(other[n]);
    LOCK_ENDED(&s.lock);
    started_last = started;
    return s.code;
}
