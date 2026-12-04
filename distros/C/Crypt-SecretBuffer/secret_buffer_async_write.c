/*
 * Async write implementation
 *
 * This writes a span of bytes from a SecretBuffer into a file handle, and if it would block,
 * starts a background thread to continue pumping the bytes into it.  The more sensible way to
 * go is to just use IPC::Run, but this enables the $sb->as_pipe feature without a dependency
 * on IPC::Run.
 */

typedef struct {
   /* One refcount is held by each Perl object referencing this, and one by the worker thread */
   int refcount;
#ifdef WIN32
   CRITICAL_SECTION cs;
   HANDLE readyEvent, threadHandle, fd;
   #define ASYNC_RESULT_MUTEX_LOCK(x)      EnterCriticalSection(&((x)->cs))
   #define ASYNC_RESULT_MUTEX_UNLOCK(x)    LeaveCriticalSection(&((x)->cs))
   #define ASYNC_RESULT_IS_THREAD_ALIVE(x) (WaitForSingleObject((x)->threadHandle, 0) == WAIT_TIMEOUT)
   #define ASYNC_RESULT_DETACH_THREAD(x)   CloseHandle((x)->threadHandle)
   #define ASYNC_RESULT_NOTIFY_READY(x)    SetEvent((x)->readyEvent)
#else
   pthread_mutex_t mutex;
   pthread_cond_t cond;
   pthread_t threadHandle;
   int fd;
   #define ASYNC_RESULT_MUTEX_LOCK(x)      pthread_mutex_lock(&((x)->mutex))
   #define ASYNC_RESULT_MUTEX_UNLOCK(x)    pthread_mutex_unlock(&((x)->mutex))
   #define ASYNC_RESULT_IS_THREAD_ALIVE(x) (pthread_kill((x)->threadHandle, 0) == 0)
   #define ASYNC_RESULT_DETACH_THREAD(x)   pthread_detach((x)->threadHandle)
   #define ASYNC_RESULT_NOTIFY_READY(x)    pthread_cond_broadcast(&((x)->cond))
#endif
   /* thread_created: threadHandle is valid
    * thread_detached: threadHandle was detached (POSIX) or closed (Win32) and must not be used
    * thread_done: the worker released its half (secret wiped, fd closed)
    * ready: os_err and total_written are final
    */
   bool thread_created, thread_detached, thread_done, ready;
   IV os_err;
   IV total_written;
   IV secret_len;
   char secret[];
} secret_buffer_async_result;

static SV *secret_buffer_async_result_wrap_with_object(pTHX_ secret_buffer_async_result *result) {
   SV *ref= sv_2mortal(newRV_noinc(newSV(0)));
   MAGIC *mg= sv_magicext(SvRV(ref), NULL, PERL_MAGIC_ext, &secret_buffer_async_result_magic_vtbl, (const char *)result, 0);
#ifdef USE_ITHREADS
   mg->mg_flags |= MGf_DUP;
#else
   PERL_UNUSED_VAR(mg);
#endif
   return sv_bless(ref, gv_stashpv("Crypt::SecretBuffer::AsyncResult", GV_ADD));
}

static secret_buffer_async_result* secret_buffer_async_result_from_magic(SV *obj, int flags) {
   dTHX;
   return (secret_buffer_async_result*) secret_buffer_X_from_magic(aTHX_
      obj, flags, &secret_buffer_async_result_magic_vtbl, "secret_buffer_async_result", NULL);
}

static secret_buffer_async_result *secret_buffer_async_result_new(int fd, secret_buffer *buf, size_t ofs, size_t count) {
#ifdef WIN32
   /* On Win32, Perl redefines 'malloc' and 'free' to call methods on the perl thread instance
    * which would be bad when a thread which perl is not aware of is the one calling 'free'.
    * So use Win32 API GlobalAlloc/GlobalFree.
    */
   secret_buffer_async_result *result= (secret_buffer_async_result *)
      GlobalAlloc(GMEM_FIXED|GMEM_ZEROINIT, sizeof(secret_buffer_async_result) + count);
   if (!result)
      croak_with_syserror("malloc(sizeof(secret_buffer_async_result) + count)", GetLastError());
   Zero(((char*)result), sizeof(secret_buffer_async_result) + count, char);
   /* Duplicate the file handle for the thread */
   if (fd >= 0) {
      if (!DuplicateHandle(GetCurrentProcess(), (HANDLE)_get_osfhandle(fd), GetCurrentProcess(), &result->fd,
            0, FALSE, DUPLICATE_SAME_ACCESS)
      ) {
         GlobalFree(result);
         croak_with_syserror("DuplicateHandle", GetLastError());
      }
   } else {
      result->fd= INVALID_HANDLE_VALUE;
   }
   result->readyEvent= CreateEvent(NULL, TRUE, FALSE, NULL); /* manual-reset, initially unsignaled */
   if (result->readyEvent == NULL) {
      DWORD err= GetLastError();
      if (result->fd != INVALID_HANDLE_VALUE)
         CloseHandle(result->fd);
      GlobalFree(result);
      croak_with_syserror("CreateEvent", err);
   }
   InitializeCriticalSection(&result->cs);
#else /* POSIX */
   secret_buffer_async_result *result= (secret_buffer_async_result *)
      malloc(sizeof(secret_buffer_async_result) + count);
   if (!result)
      croak("malloc(sizeof(secret_buffer_async_result) + count) failed");
   Zero(((char*)result), sizeof(secret_buffer_async_result) + count, char);
   result->fd= fd >= 0? dup(fd) : -1;
   if (result->fd < 0) {
      int err= errno;
      free(result);
      croak_with_syserror("dup", err);
   }
   pthread_mutex_init(&result->mutex, NULL);
   pthread_cond_init(&result->cond, NULL);
#endif
   if (count)
      memcpy(result->secret, buf->data + ofs, count);
   result->secret_len= count;
   result->refcount= 1;
   return result;
}

/* Release the worker thread's half of the state: record the outcome, wipe the copy of the
 * secret, close the file handle, and wake anyone waiting.  Mutex must be held.
 */
static void secret_buffer_async_result_finish_thread_half(secret_buffer_async_result *result, IV os_err) {
   result->thread_done= true;
   result->os_err= os_err;
   result->ready= true;
   secret_buffer_wipe(result->secret, result->secret_len);
#ifdef WIN32
   if (result->fd != INVALID_HANDLE_VALUE)
      CloseHandle(result->fd);
   result->fd= INVALID_HANDLE_VALUE;
#else
   if (result->fd >= 0)
      close(result->fd);
   result->fd= -1;
#endif
   ASYNC_RESULT_NOTIFY_READY(result);
}

/* Drop one reference.  The worker thread calls this once when it finishes (passing its
 * error code), and each Perl object calls it once when freed.
 */
static void secret_buffer_async_result_release(secret_buffer_async_result *result, bool from_thread, IV os_err) {
   bool destroy, thread_died= false;
   ASYNC_RESULT_MUTEX_LOCK(result);
   if (from_thread)
      secret_buffer_async_result_finish_thread_half(result, os_err);
   else {
      /* Check whether the thread exited without cleaning up, and release its half if so.
       * The handle can only be checked if it hasn't been detached yet. */
      if (result->thread_created && !result->thread_detached && !result->thread_done
         && !ASYNC_RESULT_IS_THREAD_ALIVE(result)
      ) {
         thread_died= true;
         secret_buffer_async_result_finish_thread_half(result, 0);
         --result->refcount;
      }
      /* Perl will no longer check on the thread, so detach it (only once) so that its
       * resources are freed when it exits. */
      if (result->thread_created && !result->thread_detached) {
         ASYNC_RESULT_DETACH_THREAD(result);
         result->thread_detached= true;
      }
   }
   destroy= --result->refcount == 0;
   ASYNC_RESULT_MUTEX_UNLOCK(result);
   /* can't destroy mutexes while locked */
   if (destroy) {
#ifdef WIN32
      DeleteCriticalSection(&result->cs);
      CloseHandle(result->readyEvent);
      if (result->fd != INVALID_HANDLE_VALUE)
         CloseHandle(result->fd);
      GlobalFree(result);
#else
      pthread_mutex_destroy(&result->mutex);
      pthread_cond_destroy(&result->cond);
      if (result->fd >= 0)
         close(result->fd);
      free(result);
#endif
   }
   /* warn after unlocking, since warn could die */
   if (thread_died) {
      dTHX;
      warn("writer thread died without cleaning up");
   }
}

static void secret_buffer_async_result_acquire(secret_buffer_async_result *result) {
   ASYNC_RESULT_MUTEX_LOCK(result);
   ++result->refcount;
   ASYNC_RESULT_MUTEX_UNLOCK(result);
}

static int secret_buffer_async_result_magic_free(pTHX_ SV *sv, MAGIC *mg) {
   if (mg->mg_ptr)
      secret_buffer_async_result_release((secret_buffer_async_result *) mg->mg_ptr, false, 0);
   mg->mg_ptr= NULL;
   return 0;
}
#ifdef USE_ITHREADS
int secret_buffer_async_result_magic_dup(pTHX_ MAGIC *mg, CLONE_PARAMS *p) {
   secret_buffer_async_result_acquire((secret_buffer_async_result *) mg->mg_ptr);
   return 0;
}
#endif

bool secret_buffer_async_result_recv(secret_buffer_async_result *result, IV timeout_msec, IV *total_written, IV *os_err) {
   bool ready;
#ifdef WIN32
   DWORD ret = WaitForSingleObject(result->readyEvent, timeout_msec < 0? INFINITE : timeout_msec);
   if (ret == WAIT_TIMEOUT)
      return false;
   if (ret != WAIT_OBJECT_0)
      croak_with_syserror("WaitForSingleObject", GetLastError());
   ASYNC_RESULT_MUTEX_LOCK(result);
#else
   struct timespec ts;
   /* timedwait operates on absolute wallclock time
    * This is sort of dangerous since wallclock time can change... but the only
    * alternative I see would be to play with the alarm signal.
    */
   if (timeout_msec >= 0) {
      clock_gettime(CLOCK_REALTIME, &ts);
      ts.tv_sec += timeout_msec / 1000;
      ts.tv_nsec += (timeout_msec % 1000) * 1000000;
      if (ts.tv_nsec >= 1000000000) {
         ts.tv_sec += 1;
         ts.tv_nsec -= 1000000000;
      }
   }
   ASYNC_RESULT_MUTEX_LOCK(result);
   /* Wait until data is ready or timeout occurs */
   while (!result->ready) {
      int rc = timeout_msec < 0? pthread_cond_wait(&result->cond, &result->mutex)
         : pthread_cond_timedwait(&result->cond, &result->mutex, &ts);
      if (rc == ETIMEDOUT)
         break;
   }
#endif
   /* If the result is ready (possibly from before this call), report it */
   ready= result->ready;
   if (ready) {
      if (total_written) *total_written= result->total_written;
      if (os_err) *os_err= result->os_err;
   }
   ASYNC_RESULT_MUTEX_UNLOCK(result);
   return ready;
}

bool secret_buffer_result_check(SV *promise_ref, int timeout_msec, IV *wrote, IV *os_err) {
   return secret_buffer_async_result_recv(
      secret_buffer_async_result_from_magic(promise_ref, SECRET_BUFFER_MAGIC_OR_DIE),
      timeout_msec, wrote, os_err);
}


/* Worker thread for background writing.
 * This thread receives a copy of the secret in the secret_buffer_async_result
 * (along with a duplicated file handle) and it uses blocking writes to push the
 * data through the handle.  It updates total_written as it goes, then releases its
 * reference, which records the error code, wipes the secret, closes the handle, and
 * wakes the main thread.  The main thread counted this thread's reference before
 * creating it.
 */
#ifdef WIN32
DWORD WINAPI secret_buffer_async_writer(LPVOID arg) {
#else
void *secret_buffer_async_writer(void *arg) {
#endif
   secret_buffer_async_result *result = (secret_buffer_async_result *) arg;
   IV os_err= 0;
   /* no need to lock mutex for the written/secret/fd fields since the receiver isn't
    * allowed to use them until this thread sets 'ready' or thread dies */
#ifdef WIN32
   while (result->total_written < result->secret_len) {
      DWORD wrote;
      if (!WriteFile((HANDLE) result->fd, result->secret + result->total_written,
         (DWORD)(result->secret_len - result->total_written), &wrote, NULL)
      ) {
         os_err= GetLastError();
         break;
      }
      if (wrote == 0)
         break;
      result->total_written += wrote;
   }
#else /* POSIX */
   /* Blocking mode assumed */
   while (result->total_written < result->secret_len) {
      ssize_t wrote= write(result->fd, result->secret + result->total_written,
                     result->secret_len - result->total_written);
      if (wrote <= 0) {
         if (wrote < 0 && errno == EINTR)
            continue;
         else if (wrote < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            /* it's a nonblocking handle. use select() to wait for it to become writable */
            fd_set writeable;
            FD_ZERO(&writeable);
            FD_SET(result->fd, &writeable);
            if (select(result->fd + 1, NULL, &writeable, NULL, NULL) > 0 || errno == EINTR)
               /* next write attempt should make progress */
               continue;
            /* something went wrong, bail out */
         }
         os_err= wrote == 0? 0 : errno;
         break;
      }
      result->total_written += wrote;
   }
#endif /* POSIX */
   secret_buffer_async_result_release(result, true, os_err);
   return 0;
}

IV secret_buffer_write_async(secret_buffer *buf, PerlIO *fh, IV offset, IV count, SV **ref_out) {
   dTHX;
   IV total_written= 0;
   secret_buffer_async_result *result= NULL;
   int fd;
   /* translate negative offset or negative count, in the manner of substr */
   offset= normalize_offset(offset, buf->len);
   count= normalize_offset(count, buf->len - offset);
   /* flush any buffered data already on the handle */
   PerlIO_flush(fh);

   if (count == 0)
      return 0;

   fd= PerlIO_fileno(fh);
   if (fd < 0)
      croak("Invalid file descriptor");
#ifdef WIN32
   /* On Windows, there is no universal way to attempt a nonblocking write.  So, check if its a
      pipe, and then use nonblocking pipe write, and otherwise always create the worker thread.
      The intent for this module is to write small secrets on pipes, so in most cases the
      thread won't be created anyway.
    */
   {
      HANDLE hFile = (HANDLE)_get_osfhandle(fd), thread;
      if (GetFileType(hFile) == FILE_TYPE_PIPE) {
         DWORD origPipeMode = 0;
         DWORD bytesWritten, lastError;
         BOOL success;

         if (!GetNamedPipeHandleState(hFile, &origPipeMode, NULL, NULL, NULL, NULL, 0))
            croak_with_syserror("GetNamedPipeHandleState", GetLastError());
         if (!(origPipeMode & PIPE_NOWAIT)) {
            /* Set pipe to non-blocking mode temporarily */
            DWORD nonBlockMode = PIPE_NOWAIT;
            if (!SetNamedPipeHandleState(hFile, &nonBlockMode, NULL, NULL))
               croak_with_syserror("SetNamedPipeHandleState", GetLastError());
         }

         /* Try nonblocking write */
         success= WriteFile(hFile, buf->data + offset, count, &bytesWritten, NULL);
         lastError = GetLastError();

         /* Restore original pipe state */
         if (!(origPipeMode & PIPE_NOWAIT)) {
            SetNamedPipeHandleState(hFile, &origPipeMode, NULL, NULL);
            SetLastError(lastError);
         }

         if (success && bytesWritten == count)
            return count; /* Write completed immediately */
         else if (!success && lastError != ERROR_NO_DATA)
            /* an actual error */
            return -1;
         total_written= (IV) bytesWritten;
      }
      /* Launch thread.  Count the thread's reference before it starts. */
      result= secret_buffer_async_result_new(fd, buf, offset, count);
      result->total_written= total_written;
      result->refcount= 2;
      thread= CreateThread(
         NULL,                   /* default security attributes */
         0,                      /* default stack size */
         (LPTHREAD_START_ROUTINE)secret_buffer_async_writer,
         result,                 /* thread parameter */
         0,                      /* default creation flags */
         NULL);                  /* receive thread identifier */
      if (thread == NULL) {
         DWORD err= GetLastError();
         result->refcount= 1;
         secret_buffer_async_result_release(result, false, 0);
         croak_with_syserror("Failed to create thread", err);
      }
      ASYNC_RESULT_MUTEX_LOCK(result);
      result->threadHandle= thread;
      result->thread_created= true;
      ASYNC_RESULT_MUTEX_UNLOCK(result);
   }
#else /* POSIX */
   {
      pthread_t thread;
      int err;
      /* Set non-blocking mode if needed */
      int old_flags = fcntl(fd, F_GETFL);
      if (!(old_flags & O_NONBLOCK))
         if (fcntl(fd, F_SETFL, old_flags | O_NONBLOCK) < 0)
            croak_with_syserror("Failed to set nonblocking mode on handle", errno);

      /* First write attempt */
      total_written = write(fd, buf->data + offset, count);

      /* Restore blocking mode if we changed it */
      if (!(old_flags & O_NONBLOCK)) {
         int save_errno= errno;
         fcntl(fd, F_SETFL, old_flags);
         errno= save_errno;
      }

      if (total_written == count)
         return count; /* Write completed immediately */
      else if (total_written < 0 && errno != EAGAIN && errno != EWOULDBLOCK)
         return -1; /* actual error */
      if (total_written < 0)
         total_written= 0;
      /* launch thread.  Count the thread's reference before it starts. */
      result= secret_buffer_async_result_new(fd, buf, offset, count);
      result->total_written= total_written;
      result->refcount= 2;
      err= pthread_create(&thread, NULL, secret_buffer_async_writer, result);
      if (err != 0) {
         result->refcount= 1;
         secret_buffer_async_result_release(result, false, 0);
         croak_with_syserror("Failed to create thread", err);
      }
      ASYNC_RESULT_MUTEX_LOCK(result);
      result->threadHandle= thread;
      result->thread_created= true;
      ASYNC_RESULT_MUTEX_UNLOCK(result);
   } /* POSIX */
#endif
   if (ref_out)
      /* Caller requests a reference to the result */
      *ref_out= secret_buffer_async_result_wrap_with_object(aTHX_ result);
   else
      /* nobody cares, so release our reference to the result.  The thread will carry on silently */
      secret_buffer_async_result_release(result, false, 0);
   return 0;
}
