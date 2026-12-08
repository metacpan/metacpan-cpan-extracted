#define CONTROL_TERMINATE 't'
#define CONTROL_REWATCH   'r'

// How often to re-inspect a socket whose status can't be waited on with poll()
#define WATCH_RECHECK_MS  500
// Upper limit of the poll() timeout
#define WATCH_MAX_WAIT_MS 10000
// The lookup table for the poll set is limited to 16-bit indices, and one is the control pipe
#define WATCH_LIST_MAX    (POLLFD_RBHASH_MAX_ELEMENTS_16 - 1)
// Consecutive failures of poll() which are tolerated (with a delay between) before giving up
#define WATCH_POLL_RETRIES 20
#define WATCH_POLL_RETRY_DELAY_MS 50

// Lifecycle of the watch thread.  The state is only changed while holding the mutex.
#define WATCH_THREAD_NONE    0  // no thread and no control pipe
#define WATCH_THREAD_RUNNING 1
#define WATCH_THREAD_EXITED  2  // thread ended by request, and needs joined
#define WATCH_THREAD_FAILED  3  // thread ended from a fatal error, and needs joined

static pthread_t        watch_thread;
static int     volatile watch_thread_state= WATCH_THREAD_NONE;
static const char
              *volatile watch_thread_fail_reason= NULL; // set when state is FAILED
static int     volatile watch_thread_fail_errno= 0;
static int              control_pipe[2]= { -1, -1 };
static pid_t   volatile watch_thread_pid= 0;       // process which owns the thread and pipe, else 0
static sigset_t         watch_thread_orig_sigmask; // signal mask of main thread, for exec
static pthread_mutex_t  watch_list_mutex= PTHREAD_MUTEX_INITIALIZER;
static int     volatile watch_list_count= 0,
                        watch_list_alloc= 0;
static struct socketalarm
    *volatile *volatile watch_list= NULL;

// The buffer for poll() is used by the watch thread while not holding the mutex, but the
// watch thread must not call malloc/free (perl's allocator might not be thread-safe), so
// the buffer gets handed back and forth:
//  * A perl thread allocates 'watch_pollset_next' when more capacity is needed.
//  * The watch thread adopts 'next' as its current buffer, and moves the previous buffer
//    to 'watch_pollset_old'.
//  * A perl thread frees 'old'.
// All of these exchanges happen while holding the mutex.
static struct pollfd   *watch_pollset= NULL,
                       *watch_pollset_next= NULL,
                       *watch_pollset_old= NULL;
static int              watch_pollset_capacity= 0,
                        watch_pollset_next_capacity= 0;

// Number of hash buckets for a poll set; must be a power of 2
#define WATCH_POLLSET_BUCKETS(capacity) \
   ((capacity) < 16? 16 : (capacity) < 128? 32 : (capacity) < 1024? 64 : 256)
// The poll set is an array of pollfd followed by the rbhash that indexes them by fd
#define WATCH_POLLSET_SIZEOF(capacity) \
   ( sizeof(struct pollfd) * (capacity) \
   + POLLFD_RBHASH_SIZEOF(capacity, WATCH_POLLSET_BUCKETS(capacity)) )

// May only be called by a Perl interpreter thread
static bool watch_list_add(struct socketalarm *alarm);
// May only be called by a Perl interpreter thread
static bool watch_list_remove(struct socketalarm *alarm);
static void watch_list_item_get_status(struct socketalarm *alarm, int *cur_action_out);
static void shutdown_watch_thread();
static void* watch_thread_main(void*);

// Error reporting for code that runs in the watch thread, where perl's warn() is not
// available.  These write directly to file descriptor 2 without using stdio.
static void watch_thread_log(const char *buffer, int len);
// Write a formatted warning.  A prefix and newline are added.
static void watch_thread_warn(const char *fmt, ...);
// Report failure of 'what' using the current value of errno.
static void watch_thread_perror(const char *what);
// Same, but safe to call in a child process created by fork from the watch thread
// (does not call strerror, which might use locks held by other threads at time of fork)
static void watch_thread_perror_forked(const char *what);
