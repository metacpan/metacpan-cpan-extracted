#include "pollfd_rbhash.c"

// Returns false when time to exit
static bool do_watch();

void watch_thread_log(const char *buffer, int len) {
   int unused= write(2, len <= 0? "error\n":buffer, len <= 0? 6 : len);
   (void) unused;
}
// Warnings are always reported.  Debug tracing is only compiled on request.
void watch_thread_warn(const char *fmt, ...) {
   static const char prefix[]= "IO::SocketAlarm: ";
   char buf[320];
   int len, prefix_len= sizeof(prefix)-1;
   va_list ap;
   memcpy(buf, prefix, prefix_len);
   va_start(ap, fmt);
   len= vsnprintf(buf + prefix_len, sizeof(buf) - prefix_len - 1, fmt, ap);
   va_end(ap);
   if (len < 0)
      len= 0;
   else if (len > (int)(sizeof(buf) - prefix_len - 2))
      len= sizeof(buf) - prefix_len - 2;
   len += prefix_len;
   buf[len++]= '\n';
   watch_thread_log(buf, len);
}
#ifdef WATCHTHREAD_DEBUGGING
#define WATCHTHREAD_DEBUG(fmt, ...) watch_thread_log(msgbuf, snprintf(msgbuf, sizeof(msgbuf), fmt, ##__VA_ARGS__ ))
#else
#define WATCHTHREAD_DEBUG(fmt, ...) ((void)0)
#endif

void watch_thread_perror(const char *what) {
   int err= errno;
   watch_thread_warn("%s failed: %s (errno %d)", what, strerror(err), err);
}

void watch_thread_perror_forked(const char *what) {
   int err= errno;
   watch_thread_warn("%s failed: errno %d", what, err);
}

// This is the only way that the watch thread ends.  It records why, so that the perl
// threads know there is no longer a thread reading the control pipe, and can report the
// problem and start a new one.  Must be called without holding the mutex, and the thread
// must not use the mutex or the watch list afterward.
// Always returns false, for convenience of do_watch.
static bool watch_thread_stop(int state, const char *reason, int err) {
   if (state == WATCH_THREAD_FAILED) {
      if (err)
         watch_thread_warn("watch thread stopped: %s: %s (errno %d)", reason, strerror(err), err);
      else
         watch_thread_warn("watch thread stopped: %s", reason);
   }
   if (pthread_mutex_lock(&watch_list_mutex))
      abort(); // should never fail
   watch_thread_fail_reason= reason;
   watch_thread_fail_errno= err;
   watch_thread_state= state;
   pthread_mutex_unlock(&watch_list_mutex);
   return false;
}

void* watch_thread_main(void* unused) {
   while (do_watch()) {}
   return NULL;
}

// Which poll() events need requested in order to detect the events of this alarm
static int alarm_poll_events(struct socketalarm *alarm) {
   int events= 0, mask= alarm->event_mask;
   #ifdef POLLRDHUP
   if (mask & EVENT_SHUT)
      events |= POLLRDHUP;
   #endif
   // If a fd gets data in the queue, there is no way to wait exclusively for the EOF
   // event.  (unwaitable will be set if data was found queued in the buffer)
   if ((mask & EVENT_EOF) && !alarm->unwaitable)
      events |= POLLIN;
   if (mask & EVENT_IN)
      events |= POLLIN;
   if (mask & EVENT_PRI)
      events |= POLLPRI;
   return events;
}

// One iteration of the watch thread: build a poll set from the watch list, wait, and then
// run the actions of any alarm whose events occurred.
//
// Every path through this function must either block in poll(), or make progress that
// prevents the same condition from waking the next iteration, so that the thread can never
// spin.  In particular, poll() is level-triggered and reports POLLHUP/POLLERR/POLLNVAL
// whether requested or not, so any alarm which woke poll() without being triggered gets
// flagged as 'unpollable' and is then inspected on a timer instead.
bool do_watch() {
   static int poll_failures= 0; // only used by watch thread
   struct pollfd *pollset;
   void *rbhash;
   struct timespec wake_time= { 0, -1 };
   int capacity, buckets, n_poll, i, n, delay= WATCH_MAX_WAIT_MS;
   char msgbuf[128];
   
   if (pthread_mutex_lock(&watch_list_mutex))
      abort(); // should never fail
   // Did a perl thread supply a larger buffer?
   if (watch_pollset_next) {
      watch_pollset_old= watch_pollset; // a perl thread will free this
      watch_pollset= watch_pollset_next;
      watch_pollset_capacity= watch_pollset_next_capacity;
      watch_pollset_next= NULL;
   }
   pollset= watch_pollset;
   capacity= watch_pollset_capacity;
   if (!pollset || capacity < 1) {
      pthread_mutex_unlock(&watch_list_mutex);
      return watch_thread_stop(WATCH_THREAD_FAILED, "BUG: no poll buffer", 0);
   }
   buckets= WATCH_POLLSET_BUCKETS(capacity);
   rbhash= pollset + capacity;
   memset(pollset, 0, WATCH_POLLSET_SIZEOF(capacity));
   
   // first fd is always our control socket
   pollset[0].fd= control_pipe[0];
   pollset[0].events= POLLIN;
   n_poll= 1;
   WATCHTHREAD_DEBUG("watch_thread loop iter, watch_list_count=%d capacity=%d buckets=%d\n", watch_list_count, capacity, buckets);
   for (i= 0, n= watch_list_count; i < n; i++) {
      struct socketalarm *alarm= watch_list[i];
      int fd= alarm->watch_fd;
      // Ignore watches that finished.  Main thread needs to clean these up.
      if (alarm->cur_action >= alarm->action_count)
         continue;
      // If the socketalarm is in the process of being executed and stopped at
      // a 'sleep' command, factor that into the wake time.
      if (alarm->cur_action >= 0) {
         if (alarm->wake_ts.tv_nsec != -1
            && (wake_time.tv_nsec == -1
             || wake_time.tv_sec > alarm->wake_ts.tv_sec
             || (wake_time.tv_sec == alarm->wake_ts.tv_sec && wake_time.tv_nsec > alarm->wake_ts.tv_nsec)
            )
         ) {
            wake_time.tv_sec= alarm->wake_ts.tv_sec;
            wake_time.tv_nsec= alarm->wake_ts.tv_nsec;
         }
      }
      // This fd is currently reporting a status that poll() can't be told to ignore,
      // so don't poll it, and inspect it on a timer instead.
      else if (alarm->unpollable) {
         delay= WATCH_RECHECK_MS;
      }
      else {
         int poll_i;
         // The perl threads guarantee capacity for every alarm plus the control pipe
         if (n_poll >= capacity) {
            watch_thread_warn("BUG: poll buffer too small");
            break;
         }
         // Find a pollset slot for this file descriptor, collapsing duplicates.
         // The next unused one is at [n_poll], which has NodeID n_poll+1
         poll_i= -1 + (int)pollfd_rbhash_insert_fd(rbhash, capacity, n_poll+1, fd & (buckets-1), fd);
         if (poll_i < 0) { // corrupt datastruct, should never happen
            watch_thread_warn("BUG: corrupt pollfd_rbhash");
            break;
         }
         if (poll_i == n_poll) { // using the new uninitialized one?
            pollset[poll_i].fd= fd;
            pollset[poll_i].events= 0;
            ++n_poll;
         }
         // Add the poll flags of this socketalarm
         pollset[poll_i].events |= alarm_poll_events(alarm);
         // If waiting for EOF and there is data in the queue, we have to wake up
         // periodically to check the socket.
         if ((alarm->event_mask & EVENT_EOF) && alarm->unwaitable)
            delay= WATCH_RECHECK_MS;
         // According to poll docs, it is a bug to assume closing a socket in one thread
         // will wake a 'poll' in another thread, so if the user wants to know about this
         // condition, we have to loop more quickly.
         if (alarm->event_mask & EVENT_CLOSE)
            delay= WATCH_RECHECK_MS;
      }
   }
   pthread_mutex_unlock(&watch_list_mutex);

   // If there is a defined wake-time, truncate the delay if the wake-time comes first
   if (wake_time.tv_nsec != -1) {
      struct timespec now_ts= { 0, -1 };
      if (lazy_build_now_ts(&now_ts)) {
         // subtract to find out delay. poll only has millisecond precision anyway.
         // Compare before converting to int, in case of a very long sleep.
         double wake_delay= ((double)wake_time.tv_sec - (double)now_ts.tv_sec) * 1000
            + (wake_time.tv_nsec - now_ts.tv_nsec)/1000000;
         if (wake_delay < delay)
            delay= wake_delay < 0? 0 : (int) wake_delay;
      }
   }
   WATCHTHREAD_DEBUG("poll(n=%d delay=%d)\n", n_poll, delay);
   if (poll(pollset, n_poll, delay < 0? 0 : delay) < 0) {
      int err= errno;
      // These errors might be temporary.  (EINTR is not expected, since all signals are
      // blocked in this thread)  Wait before trying again so that a persistent error
      // can't become a busy-loop, and give up if it doesn't clear.
      if ((err == EINTR || err == EAGAIN || err == ENOMEM) && ++poll_failures <= WATCH_POLL_RETRIES) {
         struct timespec retry_delay= { 0, WATCH_POLL_RETRY_DELAY_MS * 1000000L };
         nanosleep(&retry_delay, NULL);
         return true;
      }
      poll_failures= 0;
      return watch_thread_stop(WATCH_THREAD_FAILED, "poll", err);
   }
   poll_failures= 0;
   for (i= 0; i < n_poll; i++) {
      int e= pollset[i].revents;
      (void) e; // unused unless debugging
      WATCHTHREAD_DEBUG("  fd=%3d revents=%02X (%s%s%s%s%s%s%s)\n", pollset[i].fd, e,
         e&POLLIN? " IN":"", e&POLLPRI? " PRI":"", e&POLLOUT? " OUT":"",
      #ifdef POLLRDHUP
         e&POLLRDHUP? " RDHUP":"",
      #else
         "",
      #endif
         e&POLLERR? " ERR":"", e&POLLHUP? " HUP":"", e&POLLNVAL? " NVAL":"");
   }
   
   // First, did we get new control messages?  The pipe is non-blocking, so read all of
   // them.  Any status on the pipe other than available messages is fatal, because it
   // would be reported again by every later poll().
   if (pollset[0].revents) {
      char buf[64];
      bool terminate= false;
      int total= 0;
      for (;;) {
         ssize_t got= read(pollset[0].fd, buf, sizeof(buf));
         if (got > 0) {
            total += got;
            for (i= 0; i < got; i++)
               if (buf[i] == CONTROL_TERMINATE)
                  terminate= true;
            if (got < (ssize_t) sizeof(buf))
               break;
         }
         else if (got == 0)
            return watch_thread_stop(WATCH_THREAD_FAILED, "control pipe closed", 0);
         else if (errno == EAGAIN || errno == EWOULDBLOCK)
            break;
         else if (errno != EINTR)
            return watch_thread_stop(WATCH_THREAD_FAILED, "read(control_pipe)", errno);
      }
      if (!total)
         return watch_thread_stop(WATCH_THREAD_FAILED, "control pipe reported an error status", 0);
      if (terminate) { // intentional exit
         WATCHTHREAD_DEBUG("terminate received\n");
         return watch_thread_stop(WATCH_THREAD_EXITED, NULL, 0);
      }
      // else its CONTROL_REWATCH, which means we should start over with new alarms to watch
      WATCHTHREAD_DEBUG("got REWATCH, starting over\n");
      return true;
   }
   
   // Now, process all of the socketalarms using the statuses from the pollfd
   if (pthread_mutex_lock(&watch_list_mutex))
      abort(); // should never fail
   for (i= 0, n= watch_list_count; i < n; i++) {
      struct socketalarm *alarm= watch_list[i];
      // Ignore watches that finished.
      if (alarm->cur_action >= alarm->action_count)
         continue;
      // If it has not been triggered yet, see if it is now
      if (alarm->cur_action == -1) {
         bool trigger= false;
         int fd= alarm->watch_fd, revents= 0;
         struct stat statbuf;
         // Is it still the same socket that we intended to watch?
         if (fstat(fd, &statbuf) != 0
            || statbuf.st_dev != alarm->watch_fd_dev
            || statbuf.st_ino != alarm->watch_fd_ino
         ) {
            // fd was closed/reused.  If user watching event CLOSE, then trigger the actions,
            // else assume that the host program took care of the socket and doesn't want
            // the alarm.
            if (alarm->event_mask & EVENT_CLOSE)
               trigger= true;
            else
               alarm->cur_action= alarm->action_count;
         }
         else {
            bool recv_failed= false;
            int own_events= alarm_poll_events(alarm);
            if (alarm->unpollable) {
               // It was excluded from the main poll, so get the current status of just
               // this one, without waiting.
               struct pollfd one;
               one.fd= fd;
               one.events= own_events;
               one.revents= 0;
               if (poll(&one, 1, 0) > 0)
                  revents= one.revents;
            }
            else {
               int poll_i= -1 + (int) pollfd_rbhash_find_fd(rbhash, capacity, fd & (buckets-1), fd);
               // Did we poll this fd?
               if (poll_i < 0)
                  // can only happen if watch_list changed while we let go of the mutex (or a bug in rbhash)
                  continue;
               // The pollfd is shared with other alarms on the same fd, so only consider
               // the events relevant to this one, and the ones that can't be masked.
               revents= pollset[poll_i].revents & (own_events|POLLHUP|POLLERR|POLLNVAL);
            }
            trigger= ((alarm->event_mask & EVENT_SHUT) && (revents &
            #ifdef POLLRDHUP
                        (POLLHUP|POLLRDHUP|POLLERR)
            #else
                        (POLLHUP|POLLERR)
            #endif
                     ))
                  || ((alarm->event_mask & EVENT_IN) && (revents & POLLIN))
                  || ((alarm->event_mask & EVENT_PRI) && (revents & POLLPRI));
            // Now the tricky one, EVENT_EOF...
            // MSG_DONTWAIT means this never blocks regardless of whether the user's
            // socket is in blocking mode.
            if (!trigger && (alarm->event_mask & EVENT_EOF)
               && (alarm->unwaitable || alarm->unpollable || (revents & POLLIN))
            ) {
               int avail= recv(fd, msgbuf, sizeof(msgbuf), MSG_DONTWAIT|MSG_PEEK);
               if (avail == 0)
                  // This the zero-length read that means EOF
                  trigger= true;
               else if (avail > 0)
                  // if there is data on the socket, we are in the "unwaitable" condition
                  alarm->unwaitable= true;
               else {
                  // error conditions are not "EOF".  EAGAIN just means no data yet, and can
                  // be waited using POLLIN.  Anything else (like a socket that isn't
                  // connected) is likely to repeat, so can't be waited with poll().
                  alarm->unwaitable= false;
                  recv_failed= !(errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR);
               }
            }
            // We're playing with race conditions, so make sure one more time that we're
            // triggering on the socket we expected.
            if (trigger) {
               if ((fstat(fd, &statbuf) != 0
                  || statbuf.st_dev != alarm->watch_fd_dev
                  || statbuf.st_ino != alarm->watch_fd_ino
                  ) && !(alarm->event_mask & EVENT_CLOSE)
               ) {
                  alarm->cur_action= alarm->action_count;
                  trigger= false;
               }
            }
            // If the socket has a status which did not trigger the alarm, and which would
            // be reported again by the next poll(), then stop polling it and check it on
            // a timer instead.  This reverts as soon as the status clears.
            // (POLLIN is no longer requested once 'unwaitable' is set)
            if (!trigger) {
               int residual= revents;
               if (alarm->unwaitable && !(alarm->event_mask & EVENT_IN))
                  residual &= ~POLLIN;
               alarm->unpollable= residual != 0 || recv_failed;
            }
         }
         if (!trigger)
            continue; // don't exec_actions
      }
      socketalarm_exec_actions(alarm);
   }
   pthread_mutex_unlock(&watch_list_mutex);
   return true;
}

// Threads do not survive a fork, so if this process is a forked child of the one that
// started the watch thread, the inherited state needs reset.  The pipe is shared with the
// parent, so it must not be written, and the mutex might have been held by the parent's
// watch thread at the moment of the fork.  All alarms inherited by the child are inactive
// until started again.
// May only be called by a Perl interpreter thread, before locking the mutex.
// Since this runs before locking the mutex, it tests a single variable which only ever
// holds 0 or the current pid unless this is a forked child (in which case this is the
// only thread)
static void watch_list_check_fork() {
   int i;
   pid_t owner_pid= watch_thread_pid;
   if (owner_pid != 0 && owner_pid != getpid()) {
      watch_thread_pid= 0;
      pthread_mutex_init(&watch_list_mutex, NULL);
      close(control_pipe[0]);
      close(control_pipe[1]);
      control_pipe[0]= control_pipe[1]= -1;
      watch_thread_state= WATCH_THREAD_NONE; // there is no thread to join in this process
      for (i= 0; i < watch_list_count; i++) {
         watch_list[i]->list_ofs= -1;
         watch_list[i]= NULL;
      }
      watch_list_count= 0;
   }
}

// Remove alarms that finished running their actions.  Must hold the mutex.
static void watch_list_remove_completed() {
   int i;
   for (i= watch_list_count-1; i >= 0; --i) {
      if (watch_list[i]->cur_action >= watch_list[i]->action_count) {
         watch_list[i]->list_ofs= -1;
         if (--watch_list_count > i) {
            watch_list[i]= watch_list[watch_list_count];
            watch_list[i]->list_ofs= i;
         }
         watch_list[watch_list_count]= NULL;
      }
   }
}

// Ensure the watch thread will have a poll buffer for n_fd file descriptors.
// May only be called by a Perl interpreter thread, holding the mutex.
static void watch_pollset_reserve(int n_fd) {
   int have;
   // The watch thread is done with this one
   if (watch_pollset_old) {
      Safefree(watch_pollset_old);
      watch_pollset_old= NULL;
   }
   have= watch_pollset_next? watch_pollset_next_capacity : watch_pollset_capacity;
   if (n_fd > have) {
      int capacity= n_fd < 8? 16 : n_fd * 2;
      if (capacity > POLLFD_RBHASH_MAX_ELEMENTS_16)
         capacity= POLLFD_RBHASH_MAX_ELEMENTS_16;
      // The watch thread hasn't seen 'next' yet if it is still here, so safe to replace
      if (watch_pollset_next)
         Safefree(watch_pollset_next);
      watch_pollset_next= (struct pollfd*) safemalloc(WATCH_POLLSET_SIZEOF(capacity));
      watch_pollset_next_capacity= capacity;
   }
}

// Wake the watch thread, if there is one.  Must hold the mutex.
// Returns false if the message could not be delivered.
static bool watch_thread_notify(char msg) {
   if (watch_thread_state != WATCH_THREAD_RUNNING)
      return true;
   while (write(control_pipe[1], &msg, 1) != 1) {
      // The pipe is non-blocking.  If it is full, the thread already has plenty of
      // wakeups waiting for it.
      if (errno == EAGAIN || errno == EWOULDBLOCK)
         return true;
      if (errno != EINTR)
         return false;
   }
   return true;
}

static bool set_nonblock_cloexec(int fd) {
   int flags;
   return (flags= fcntl(fd, F_GETFL)) != -1
      && fcntl(fd, F_SETFL, flags | O_NONBLOCK) != -1
      && (flags= fcntl(fd, F_GETFD)) != -1
      && fcntl(fd, F_SETFD, flags | FD_CLOEXEC) != -1;
}

// May only be called by a Perl interpreter thread
static bool watch_list_add(struct socketalarm *alarm) {
   int i, restart_errno= 0;
   const char *error= NULL, *restart_reason= NULL;

   watch_list_check_fork();
   if (pthread_mutex_lock(&watch_list_mutex))
      croak("mutex_lock failed");

   if (!watch_list) {
      Newxz(watch_list, 16, struct socketalarm * volatile);
      watch_list_alloc= 16;
   }
   else {
      watch_list_remove_completed();
      // allocate more if needed
      if (watch_list_count >= watch_list_alloc) {
         Renew(watch_list, watch_list_alloc*2, struct socketalarm * volatile);
         watch_list_alloc= watch_list_alloc*2;
      }
   }

   i= alarm->list_ofs;
   if (i < 0) { // only add if not already added
      if (watch_list_count >= WATCH_LIST_MAX) {
         pthread_mutex_unlock(&watch_list_mutex);
         croak("Too many active alarms (max %d)", (int) WATCH_LIST_MAX);
      }
      alarm->list_ofs= watch_list_count;
      watch_list[watch_list_count++]= alarm;
      // Initialize fields that watcher uses to track status
      alarm->cur_action= -1;
      alarm->wake_ts.tv_nsec= -1;
      alarm->unwaitable= false;
      alarm->unpollable= false;
   }
   // Every alarm could be on a different fd, plus one for the control pipe
   watch_pollset_reserve(watch_list_count + 1);

   // If the thread ended, clean up after it so that a new one can be started.
   // The thread released the mutex for the last time when it set this state, so
   // it is safe to wait for it while holding the mutex.
   if (watch_thread_state == WATCH_THREAD_EXITED || watch_thread_state == WATCH_THREAD_FAILED) {
      if (watch_thread_state == WATCH_THREAD_FAILED) {
         restart_reason= watch_thread_fail_reason? watch_thread_fail_reason : "unknown";
         restart_errno= watch_thread_fail_errno;
      }
      pthread_join(watch_thread, NULL);
      close(control_pipe[0]);
      close(control_pipe[1]);
      control_pipe[0]= control_pipe[1]= -1;
      watch_thread_state= WATCH_THREAD_NONE;
      watch_thread_pid= 0;
   }

   // If the thread is not running, start it.  Also create pipe.
   if (watch_thread_state == WATCH_THREAD_NONE) {
      sigset_t mask;
      sigfillset(&mask);
      watch_thread_pid= getpid();

      if (pipe(control_pipe) != 0) {
         control_pipe[0]= control_pipe[1]= -1;
         error= "pipe() failed";
      }
      // Neither end of the pipe may ever block, and the pipe should not be
      // inherited by programs that get exec'd.
      else if (!set_nonblock_cloexec(control_pipe[0]) || !set_nonblock_cloexec(control_pipe[1]))
         error= "fcntl(control_pipe) failed";
      // Block all signals before creating thread so that the new thread inherits it,
      // then restore the original signals.
      else if (pthread_sigmask(SIG_SETMASK, &mask, &watch_thread_orig_sigmask) != 0)
         error= "pthread_sigmask(BLOCK) failed";
      else {
         // Set this first, because the thread can't change it until we release the mutex
         watch_thread_state= WATCH_THREAD_RUNNING;
         if (pthread_create(&watch_thread, NULL, (void*(*)(void*)) watch_thread_main, NULL) != 0) {
            watch_thread_state= WATCH_THREAD_NONE;
            error= "pthread_create failed";
         }
         // Always restore the signal mask, even if the thread could not be created
         if (pthread_sigmask(SIG_SETMASK, &watch_thread_orig_sigmask, NULL) != 0 && !error)
            error= "pthread_sigmask(UNBLOCK) failed";
      }
      // If there is no thread, release the pipe so that the next attempt starts over
      if (watch_thread_state == WATCH_THREAD_NONE) {
         if (control_pipe[0] >= 0) close(control_pipe[0]);
         if (control_pipe[1] >= 0) close(control_pipe[1]);
         control_pipe[0]= control_pipe[1]= -1;
         watch_thread_pid= 0;
      }
   }
   else if (!watch_thread_notify(CONTROL_REWATCH))
      error= "failed to notify watch_thread";

   pthread_mutex_unlock(&watch_list_mutex);
   if (restart_reason) {
      if (restart_errno)
         warn("IO::SocketAlarm watch thread had stopped (%s: %s); %s", restart_reason,
            strerror(restart_errno), error? "restart failed" : "restarted");
      else
         warn("IO::SocketAlarm watch thread had stopped (%s); %s", restart_reason,
            error? "restart failed" : "restarted");
   }
   if (error)
      croak("%s", error);
   return i < 0;
}

// need to lock mutex before accessing concurrent alarm fields
static void watch_list_item_get_status(struct socketalarm *alarm, int *cur_action_out) {
   watch_list_check_fork();
   if (pthread_mutex_lock(&watch_list_mutex))
      croak("mutex_lock failed");

   if (cur_action_out) *cur_action_out= alarm->cur_action;

   pthread_mutex_unlock(&watch_list_mutex);
}

// May only be called by a Perl interpreter thread
static bool watch_list_remove(struct socketalarm *alarm) {
   int i;
   bool notified= true;
   watch_list_check_fork();
   if (pthread_mutex_lock(&watch_list_mutex))
      croak("mutex_lock failed");
   watch_list_remove_completed();
   i= alarm->list_ofs;
   if (i >= 0) {
      // fill the hole in the list by moving the final item
      if (i < watch_list_count-1) {
         watch_list[i]= watch_list[watch_list_count-1];
         watch_list[i]->list_ofs= i;
      }
      --watch_list_count;
      alarm->list_ofs= -1;

      // This one was still an active watch, so need to notify thread
      //  not to listen for it anymore
      notified= watch_thread_notify(CONTROL_REWATCH);
   }
   pthread_mutex_unlock(&watch_list_mutex);
   if (!notified)
      croak("failed to notify watch_thread");
   return i >= 0;
}

// only called during Perl's END phase.  Just need to let
// things end gracefully and not have the thread go nuts
// as sockets get closed.
static void shutdown_watch_thread() {
   int i;
   bool notified;
   watch_list_check_fork();
   // Wipe the alarm list
   if (pthread_mutex_lock(&watch_list_mutex))
      croak("mutex_lock failed");
   for (i= 0; i < watch_list_count; i++) {
      watch_list[i]->list_ofs= -1;
      watch_list[i]= NULL;
   }
   watch_list_count= 0;

   // Notify the thread to stop
   notified= watch_thread_notify(CONTROL_TERMINATE);
   
   pthread_mutex_unlock(&watch_list_mutex);
   if (!notified)
      warn("write(control_pipe) failed");
   // don't bother unallocating watch_list or closing pipe, because we're exiting anyway.
   // If another alarm does get started, watch_list_add will clean up and start over.
}
