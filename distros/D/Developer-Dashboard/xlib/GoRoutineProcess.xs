MODULE = Developer::Dashboard    PACKAGE = Developer::Dashboard::GoRoutine

PROTOTYPES: ENABLE

UV
spawn(argv_array, options)
    AV *argv_array
    HV *options
  CODE:
    RETVAL = dd_spawn_process(aTHX_ argv_array, options);
  OUTPUT:
    RETVAL

SV *
write_stdin(pid, bytes)
    UV pid
    SV *bytes
  CODE:
    {
        STRLEN len = 0;
        const char *data = SvPVbyte(bytes, len);
        /* The entry is acquired for the whole write: its
           reference count holds the pipe end open, so a
           concurrent close_stdin cannot close the descriptor -
           or let its number be reused - under this write. */
        dd_stdin_entry *entry = dd_stdin_acquire(pid);
        if (entry == NULL) {
            SETERRNO(EBADF, EBADF);
            RETVAL = &PL_sv_undef;
        }
#ifdef _WIN32
        else if (len > 0x7fffffff) {
            dd_stdin_release(entry);
            SETERRNO(EINVAL, EINVAL);
            RETVAL = &PL_sv_undef;
        }
        else {
            HANDLE end = entry->end;
            HANDLE event = CreateEvent(NULL, TRUE, FALSE, NULL);
            if (event == NULL) {
                dd_stdin_release(entry);
                SETERRNO(EIO, EIO);
                RETVAL = &PL_sv_undef;
            }
            else {
                OVERLAPPED overlapped;
                ZeroMemory(&overlapped, sizeof(overlapped));
                overlapped.hEvent = event;
                /* The byte count travels in a real variable,
                   never NULL: a write that completes
                   synchronously reports its count through
                   WriteFile's own out parameter, while a
                   count read back through
                   GetOverlappedResult without waiting can
                   call that finished write incomplete and
                   throw its bytes away down the EIO path.
                   The overlapped read below stays for the
                   path that went pending. */
                DWORD transferred = 0;
                BOOL ok = WriteFile(end, data, (DWORD)len, &transferred, &overlapped);
                int synchronous = ok ? 1 : 0;
                DWORD error = ok ? ERROR_SUCCESS : GetLastError();
                int report_eagain = 0;
                DWORD settled = 0;
                if (!ok && error == ERROR_IO_PENDING) {
                    DWORD wait_result = WaitForSingleObject(event, 0);
                    if (wait_result == WAIT_OBJECT_0) {
                        ok = TRUE;
                    }
                    else {
                        /* WAIT_TIMEOUT: the pipe is full and
                           the child is not reading.
                           WAIT_FAILED or any other outcome:
                           the wait itself failed, so the
                           write's state is unknown. Either
                           way the operation is cancelled and
                           settled, and the settled count is
                           kept: bytes transferred before the
                           cancel are already the child's,
                           and reporting would-block over
                           them would make the caller resend
                           them and deliver them twice. A
                           failed wait never folds into the
                           success path - only the settle's
                           own count is believed. */
                        CancelIoEx(end, &overlapped);
                        GetOverlappedResult(end, &overlapped, &settled, TRUE);
                        report_eagain = 1;
                    }
                }
                if (report_eagain) {
                    CloseHandle(event);
                    dd_stdin_release(entry);
                    /* A settled count above zero is a
                       successful partial write, the POSIX
                       shape: the caller advances by it and
                       retries only the remainder. Would-
                       block is reported only when nothing
                       was transferred. */
                    if (settled > 0) RETVAL = newSViv((IV)settled);
                    else {
                        SETERRNO(EAGAIN, EAGAIN);
                        RETVAL = &PL_sv_undef;
                    }
                }
                else {
                    DWORD count = synchronous ? transferred : 0;
                    /* A pending write that completed during
                       the zero wait is read back with the
                       wait flag set: its event is already
                       signalled, so the read cannot block,
                       and the write can no longer be
                       discarded as ERROR_IO_INCOMPLETE on a
                       technicality when it succeeded. */
                    if (ok && !synchronous) ok = GetOverlappedResult(end, &overlapped, &count, TRUE);
                    error = ok ? ERROR_SUCCESS : GetLastError();
                    CloseHandle(event);
                    dd_stdin_release(entry);
                    if (ok && count == 0 && len > 0) {
                        /* A completed write that moved nothing
                           is would-block, exactly as the settled
                           path above rules: the synchronous
                           completion on a full pipe settles with
                           a zero count, and a nonzero write must
                           never come back as a defined zero, or
                           the caller reads a full pipe as a
                           successful write of nothing. */
                        SETERRNO(EAGAIN, EAGAIN);
                        RETVAL = &PL_sv_undef;
                    }
                    else if (ok) RETVAL = newSViv((IV)count);
                    else if (error == ERROR_BROKEN_PIPE || error == ERROR_NO_DATA) {
                        SETERRNO(EPIPE, EPIPE);
                        RETVAL = &PL_sv_undef;
                    }
                    else {
                        SETERRNO(EIO, EIO);
                        RETVAL = &PL_sv_undef;
                    }
                }
            }
        }
#else
        else {
            /* SIGPIPE is blocked for the duration of the write:
               a dead reader must come back as EPIPE, never as a
               signal that kills the calling process. A pending
               SIGPIPE raised by this write is consumed before
               the mask is restored. */
            sigset_t block_set, old_set;
            sigemptyset(&block_set);
            sigaddset(&block_set, SIGPIPE);
            pthread_sigmask(SIG_BLOCK, &block_set, &old_set);
            /* The count handed to write is bounded at
               SSIZE_MAX, mirroring the Windows branch's
               bound: past it the call fails EINVAL instead
               of writing what fits, and this surface's
               contract is a partial count for a short
               write, never an error for a long one. */
            if (len > (STRLEN)SSIZE_MAX) len = (STRLEN)SSIZE_MAX;
            ssize_t written = write(entry->end, data, (size_t)len);
            int error = errno;
            if (written < 0 && error == EPIPE) {
                /* Drain a SIGPIPE left pending by the failed
                   write before the mask is restored, or it is
                   delivered on the restore and kills the caller.
                   sigtimedwait is not portable - macOS, a
                   supported platform, has no such call - so the
                   Linux build keeps the timed drain and the
                   other POSIX builds take the same consumption
                   by another route: sigpending names what is
                   waiting, and sigwait takes a pending SIGPIPE
                   synchronously. */
#if defined(__linux__)
                struct timespec zero;
                zero.tv_sec = 0;
                zero.tv_nsec = 0;
                while (sigtimedwait(&block_set, NULL, &zero) > 0) { }
#else
                sigset_t pending;
                if (sigpending(&pending) == 0
                    && sigismember(&pending, SIGPIPE) == 1) {
                    int drained;
                    sigwait(&block_set, &drained);
                }
#endif
            }
            pthread_sigmask(SIG_SETMASK, &old_set, NULL);
            dd_stdin_release(entry);
            if (written < 0) {
                SETERRNO(error, error);
                RETVAL = &PL_sv_undef;
            }
            else RETVAL = newSViv((IV)written);
        }
#endif
    }
  OUTPUT:
    RETVAL

int
close_stdin(pid)
    UV pid
  CODE:
    RETVAL = dd_stdin_close(pid) ? 1 : 0;
  OUTPUT:
    RETVAL

int
process_running(pid)
    UV pid
  CODE:
#ifdef _WIN32
    {
        HANDLE process = OpenProcess(SYNCHRONIZE, FALSE, (DWORD)pid);
        if (process == NULL) RETVAL = 0;
        else {
            DWORD result = WaitForSingleObject(process, 0);
            CloseHandle(process);
            if (result == WAIT_FAILED)
                croak("unable to inspect GoRoutine child process (Windows error %lu)",
                      (unsigned long)GetLastError());
            RETVAL = result == WAIT_TIMEOUT ? 1 : 0;
        }
    }
#else
    if (pid == 0 || pid > (UV)INT_MAX) RETVAL = 0;
    else if (kill((pid_t)pid, 0) == 0 || errno == EPERM) RETVAL = 1;
    else if (errno == ESRCH) RETVAL = 0;
    else croak("unable to inspect GoRoutine child process: %s", strerror(errno));
#endif
  OUTPUT:
    RETVAL

int
process_exited(pid)
    UV pid
  CODE:
    if (pid == 0)
        croak("invalid GoRoutine child process identifier");
#ifdef _WIN32
    if (pid > (UV)0xFFFFFFFFUL)
        croak("invalid GoRoutine child process identifier");
    {
        HANDLE process = OpenProcess(SYNCHRONIZE, FALSE, (DWORD)pid);
        if (process == NULL) {
            DWORD error = GetLastError();
            if (error == ERROR_INVALID_PARAMETER) RETVAL = 1;
            else croak("unable to inspect GoRoutine child process (Windows error %lu)",
                       (unsigned long)error);
        }
        else {
            DWORD result = WaitForSingleObject(process, 0);
            DWORD error = result == WAIT_FAILED ? GetLastError() : ERROR_SUCCESS;
            CloseHandle(process);
            if (result == WAIT_FAILED)
                croak("unable to inspect GoRoutine child process (Windows error %lu)",
                      (unsigned long)error);
            RETVAL = result == WAIT_OBJECT_0 ? 1 : 0;
        }
    }
#else
    {
        siginfo_t info;
        int result;
        if (pid == 0 || pid > (UV)INT_MAX)
            croak("invalid GoRoutine child process identifier");
        memset(&info, 0, sizeof(info));
        do { result = waitid(P_PID, (id_t)pid, &info, WEXITED | WNOHANG | WNOWAIT); }
        while (result < 0 && errno == EINTR);
        if (result < 0 && errno == ECHILD) {
            if (kill((pid_t)pid, 0) == 0 || errno == EPERM) RETVAL = 0;
            else if (errno == ESRCH) RETVAL = 1;
            else croak("unable to inspect GoRoutine process: %s", strerror(errno));
        }
        else if (result < 0)
            croak("unable to inspect GoRoutine child process: %s", strerror(errno));
        else RETVAL = info.si_pid != 0 ? 1 : 0;
    }
#endif
  OUTPUT:
    RETVAL

int
wait_process(pid)
    UV pid
  CODE:
    if (pid == 0)
        croak("invalid GoRoutine child process identifier");
#ifdef _WIN32
    {
        if (pid > (UV)0xFFFFFFFFUL)
            croak("invalid GoRoutine child process identifier");
        HANDLE process = OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION,
                                     FALSE, (DWORD)pid);
        DWORD wait_result, exit_code = 0;
        if (process == NULL) {
            DWORD error = GetLastError();
            if (error == ERROR_INVALID_PARAMETER) {
                /* The child has already exited and been reaped: the spawn
                   layer closes its own process handle at spawn time, so no
                   process object remains to open. Treat the child as exited.
                   No exit code survives to report, so return the
                   unknown-status code the POSIX branch uses when the wait
                   status cannot be determined. */
                RETVAL = 255;
            }
            else
                croak("unable to open GoRoutine child process (Windows error %lu)",
                      (unsigned long)error);
        }
        else {
            wait_result = WaitForSingleObject(process, INFINITE);
            if (wait_result != WAIT_OBJECT_0 || !GetExitCodeProcess(process, &exit_code)) {
                DWORD error = GetLastError();
                CloseHandle(process);
                croak("unable to wait for GoRoutine child process (Windows error %lu)",
                      (unsigned long)error);
            }
            CloseHandle(process);
            RETVAL = (int)exit_code;
        }
    }
#else
    {
        int status = 0;
        pid_t result;
        if (pid == 0 || pid > (UV)INT_MAX)
            croak("invalid GoRoutine child process identifier");
        do { result = waitpid((pid_t)pid, &status, 0); } while (result < 0 && errno == EINTR);
        if (result < 0 && errno == ECHILD) {
            /* The child has already been reaped - by another waiter in
               this process, or by the kernel under a SIGCHLD disposition
               that reaps children automatically - so no exit code
               survives to report. Answer the 255 unknown status, the
               same answer the Windows branch gives for a child whose
               process object is already gone, instead of throwing an
               error the caller cannot act on. */
            RETVAL = 255;
        }
        else if (result < 0)
            croak("unable to wait for GoRoutine child process: %s", strerror(errno));
        else if (WIFEXITED(status)) RETVAL = WEXITSTATUS(status);
        else if (WIFSIGNALED(status)) RETVAL = 128 + WTERMSIG(status);
        else RETVAL = 255;
    }
#endif
  OUTPUT:
    RETVAL

int
terminate_process(pid, signal_name="TERM")
    UV pid
    const char *signal_name
  CODE:
#ifdef _WIN32
    {
        HANDLE process;
        DWORD code;
        if (strEQ(signal_name, "KILL")) code = 137;
        else if (strEQ(signal_name, "TERM")) code = 143;
        else croak("unsupported GoRoutine termination signal '%s'", signal_name);
        process = OpenProcess(PROCESS_TERMINATE, FALSE, (DWORD)pid);
        if (process == NULL) RETVAL = 0;
        else {
            RETVAL = TerminateProcess(process, code) ? 1 : 0;
            CloseHandle(process);
        }
    }
#else
    {
        int signal_number;
        if (strEQ(signal_name, "TERM")) signal_number = SIGTERM;
        else if (strEQ(signal_name, "KILL")) signal_number = SIGKILL;
        else if (strEQ(signal_name, "HUP")) signal_number = SIGHUP;
        else if (strEQ(signal_name, "INT")) signal_number = SIGINT;
        else croak("unsupported GoRoutine termination signal '%s'", signal_name);
        if (pid == 0 || pid > (UV)INT_MAX)
            croak("invalid GoRoutine child process identifier");
        RETVAL = kill((pid_t)pid, signal_number) == 0 ? 1 : 0;
        if (!RETVAL && errno != ESRCH)
            croak("unable to terminate GoRoutine child process: %s", strerror(errno));
    }
#endif
  OUTPUT:
    RETVAL
