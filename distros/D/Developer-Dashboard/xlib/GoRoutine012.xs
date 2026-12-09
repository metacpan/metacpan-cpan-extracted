MODULE = Developer::Dashboard    PACKAGE = Developer::Dashboard::GoRoutine

PROTOTYPES: ENABLE

# _ev_invoke_callback(callback)
# Calls a Perl callback on the main thread with exit scoped to it: an
# exit() inside the callback (or in anything it calls) is caught and
# reported as the __GOROUTINE_EXIT__ token instead of terminating the
# process. Returns undef on success, or the error (string or reference)
# the callback died with. The custom runops is installed only for the
# duration of the call and is restored as soon as the callback returns,
# before mortal cleanup, so a destructor that dies there cannot leave
# it installed.
SV *
_ev_invoke_callback(callback)
    SV *callback
  CODE:
    {
        runops_proc_t saved_runops = PL_runops;
        SV *err = NULL;
        PL_runops = go_ev_runops;
        {
            dSP;
            ENTER;
            SAVETMPS;
            PUSHMARK(SP);
            PUTBACK;
            /* Clear $@ first, then read it back after the call. A
               successful G_EVAL call leaves $@ as "" (defined but
               empty) in this Perl, so definedness alone is not a die:
               the error is real only when $@ is non-empty (a reference
               is caught by SvTRUE; a false die value such as "" or 0
               still produces a non-empty message because Perl appends
               " at FILE line LINE" to it). Testing truth alone would
               miss a callback that dies with a false value and silently
               mark the routine done instead of failed. */
            sv_setsv(ERRSV, &PL_sv_undef);
            call_sv(callback, G_VOID | G_DISCARD | G_EVAL);
            /* Restore before the mortal cleanup below: FREETMPS and LEAVE
               can run destructors, and a destructor that dies would croak
               out of this frame and leave the custom runops installed. */
            PL_runops = saved_runops;
            SPAGAIN;
            if (SvOK(ERRSV) && (SvTRUE(ERRSV) || SvCUR(ERRSV) > 0)) {
                err = newSVsv(ERRSV);
                sv_setsv(ERRSV, &PL_sv_undef);
            }
            PUTBACK;
            FREETMPS;
            LEAVE;
        }
        /* Undef on success: the Perl caller tests !defined $err, so a
           defined value here (even 0) would be read as a failure. */
        RETVAL = err ? err : &PL_sv_undef;
    }
  OUTPUT:
    RETVAL

# _ev_now()
# Monotonic clock in seconds, for scheduling timers on the event loop.
# Input: none. Output: seconds since an arbitrary fixed point.
NV
_ev_now()
  CODE:
    RETVAL = go_ev_now();
  OUTPUT:
    RETVAL

# _ev_add_timer(id, when, interval, kind)
# Registers a timer trigger for a routine id. when is an absolute
# monotonic time (see _ev_now); interval 0 is one-shot, > 0 repeats;
# kind 0 fires the callback, 1 is a timeout (the Perl side cancels the
# routine with status timed_out). Input: routine id, times, kind.
void
_ev_add_timer(id, when, interval, kind)
    IV id
    NV when
    NV interval
    IV kind
  CODE:
    go_ev_add_timer((int)id, when, interval, (int)kind);

# _ev_add_io(id, fd, want_read, want_write, repeat)
# Registers an IO-readiness trigger for a routine id. fd is a Perl file
# descriptor (fileno() on a filehandle, as passed by GoRoutine.pm).
# repeat 1 keeps the trigger registered after it fires; 0 removes it.
# On Windows the descriptor is a CRT fd, and it stays one: Perl's
# headers redirect select() to win32_select(), which works on CRT fds
# through Perl's fd_set, so translating it to a SOCKET with
# _get_osfhandle would store a large SOCKET value that FD_SET writes
# past the end of the fd_set. The hang this once caused was the nfds
# argument, not the fd value: win32_select only scans fds below nfds,
# so GoRoutineEvent.h passes max_fd + 1 (see go_ev_wait).
void
_ev_add_io(id, fd, want_read, want_write, repeat)
    IV id
    IV fd
    IV want_read
    IV want_write
    IV repeat
  CODE:
#ifdef _WIN32
    go_ev_add_io((int)id, (SOCKET)fd, (int)want_read, (int)want_write, (int)repeat);
#else
    go_ev_add_io((int)id, (int)fd, (int)want_read, (int)want_write, (int)repeat);
#endif

# _ev_add_pid(id, pid)
# Registers a process-exit trigger for a routine id. The pid is checked
# without reaping it (the caller still collects it with wait_process).
void
_ev_add_pid(id, pid)
    IV id
    IV pid
  CODE:
    go_ev_add_pid((int)id, (long)pid);

# _ev_cancel(id)
# Removes every trigger registered for a routine id (timers, IO, pids).
void
_ev_cancel(id)
    IV id
  CODE:
    go_ev_cancel((int)id);

# _ev_wait(timeout_ms)
# Waits for the next trigger and returns the due routine id as a flat
# list (at most one). A positive id means run the callback; a negative
# id means a timeout fired for that routine (id is the absolute value).
# Only one id per call: a callback may block (a channel send waits for
# its receiver), and a batch collected up front cannot be reached by
# the nested wait inside that callback, so due ids are dispatched one
# at a time. timeout_ms >= 0 bounds the wait; < 0 waits until the next
# trigger, or returns at once when nothing is registered.
void
_ev_wait(timeout_ms)
    IV timeout_ms
  PPCODE:
    {
        int due[1];
        long timeout = (long)timeout_ms;
        int n = go_ev_wait(timeout, due, 1);
        if (n > 0)
            XPUSHs(sv_2mortal(newSViv(due[0])));
    }

# _ev_fail_malloc_once()
# Test-only fault injection: makes the next go_ev_wait call treat its
# pollfd malloc as failed, so the engine takes the sleep branch instead
# of busy-looping. On Windows the select path allocates nothing, so this
# is a no-op there. Production never calls it; the flag is consumed on
# use, so a single call affects exactly one wait.
void
_ev_fail_malloc_once()
  CODE:
    go_ev_fail_malloc_once();

# _eng_chan_send(name, bytes)
# Queues one frozen value on the named channel in the C engine
# registry, waiting while the queue is at the slot bound. Returns
# ENG_OK (0) or ENG_CLOSED_SEND (-1); the Perl layer turns the
# failure into a death in the calling interpreter.
IV
_eng_chan_send(name, bytes)
    const char *name
    SV *bytes
  CODE:
    {
        STRLEN len = 0;
        const char *data = SvPVbyte(bytes, len);
        RETVAL = eng_chan_send(aTHX_ name, data, (size_t)len);
    }
  OUTPUT:
    RETVAL

# _eng_chan_receive(name)
# Takes the head value of the named channel, waiting while it is
# empty and open. Returns a list: the status (ENG_OK) and the
# frozen bytes, or undef for the bytes on a closed, drained
# channel.
void
_eng_chan_receive(name)
    const char *name
  PPCODE:
    {
        char *data = NULL;
        size_t len = 0;
        int rc = eng_chan_receive(aTHX_ name, &data, &len);
        XPUSHs(sv_2mortal(newSViv(rc)));
        if (rc == ENG_OK && data) {
            XPUSHs(sv_2mortal(newSVpvn(data, (STRLEN)len)));
            eng_pool_free(data);
        }
        else {
            XPUSHs(sv_2mortal(newSVsv(&PL_sv_undef)));
        }
    }

# _eng_chan_slot(name, slot)
# Sets the named channel's dynamic queue size and wakes its
# waiters. Returns ENG_OK or ENG_NOMEM.
IV
_eng_chan_slot(name, slot)
    const char *name
    IV slot
  CODE:
    RETVAL = eng_chan_slot(aTHX_ name, (long)slot);
  OUTPUT:
    RETVAL

# _eng_chan_close(name)
# Closes the named channel and wakes every waiter. Returns ENG_OK,
# or ENG_ALREADY when the channel was already closed.
IV
_eng_chan_close(name)
    const char *name
  CODE:
    RETVAL = eng_chan_close(name);
  OUTPUT:
    RETVAL

# _eng_chan_snapshot(name)
# Returns the channel's state as a list: queue length, closed
# flag, generation, waiting receivers, waiting senders. Choose
# reasons over these snapshots.
void
_eng_chan_snapshot(name)
    const char *name
  PPCODE:
    {
        long qlen = 0, wr = 0, ws = 0, slot = 0;
        int closed = 0;
        unsigned long gen = 0;
        eng_chan_snapshot(aTHX_ name, &qlen, &closed, &gen, &wr, &ws, &slot);
        XPUSHs(sv_2mortal(newSViv(qlen)));
        XPUSHs(sv_2mortal(newSViv(closed)));
        XPUSHs(sv_2mortal(newSVuv(gen)));
        XPUSHs(sv_2mortal(newSViv(wr)));
        XPUSHs(sv_2mortal(newSViv(ws)));
        XPUSHs(sv_2mortal(newSViv(slot)));
    }

# _eng_chan_wait_change(name, gen, timeout_ms)
# Waits until the channel's generation moves past gen or the
# timeout passes. Returns 1 when the generation changed.
IV
_eng_chan_wait_change(name, gen, timeout_ms)
    const char *name
    UV gen
    IV timeout_ms
  CODE:
    RETVAL = eng_chan_wait_change(aTHX_ name, (unsigned long)gen, (long)timeout_ms);
  OUTPUT:
    RETVAL

# _eng_any_gen()
# The registry-wide change counter. choose() reads it before a
# readiness scan and sleeps on it, so a change on ANY channel
# wakes the scan (the R664 K13 fix).
UV
_eng_any_gen()
  CODE:
    RETVAL = eng_any_gen();
  OUTPUT:
    RETVAL

# _eng_any_wait(seen, timeout_ms)
# Sleeps while the registry-wide counter still equals seen, up
# to the timeout. Returns 1 when the counter moved.
IV
_eng_any_wait(seen, timeout_ms)
    UV seen
    IV timeout_ms
  CODE:
    RETVAL = eng_any_wait((unsigned long)seen, (long)timeout_ms);
  OUTPUT:
    RETVAL

# _eng_go(callback)
# Stores the callback in this call's own slot of the handoff pool
# (under a fresh engine key), clones the interpreter onto a new
# engine thread, which takes its own entry out of the clone's pool
# and runs the callback there under _ev_invoke_callback. This
# interpreter's pool entry is deleted as soon as eng_go returns:
# the clone was made synchronously inside it and carries its own
# copy. Returns 0 on success, -1 when this perl has no interpreter
# threads.
IV
_eng_go(callback)
    SV *callback
  CODE:
    {
        unsigned long key = eng_handoff_next();
        char keybuf[32];
        HV *pool = get_hv("Developer::Dashboard::GoRoutine::_ENG_CB_POOL", GV_ADD);
        snprintf(keybuf, sizeof(keybuf), "%lu", key);
        hv_store(pool, keybuf, (I32)strlen(keybuf), newSVsv(callback), 0);
        RETVAL = eng_go(aTHX_ key);
        hv_delete(pool, keybuf, (I32)strlen(keybuf), G_DISCARD);
    }
  OUTPUT:
    RETVAL

# _eng_join_all()
# Joins every engine thread not yet joined (main interpreter
# only). Returns how many threads this call joined.
IV
_eng_join_all()
  CODE:
    RETVAL = eng_join_all(aTHX);
  OUTPUT:
    RETVAL

# _eng_running()
# How many engine threads are still unjoined.
IV
_eng_running()
  CODE:
    RETVAL = eng_running(aTHX);
  OUTPUT:
    RETVAL

# _eng_active()
# How many engine threads have started and not yet finished.
IV
_eng_active()
  CODE:
    RETVAL = eng_active(aTHX);
  OUTPUT:
    RETVAL

# _eng_handle_register(fd, class, mode_hint)
# Part B's engine half: duplicates the descriptor and holds the
# duplicate in the process handle registry under a fresh token.
# The mode hint is stored and used only on Windows, whose CRT
# has no descriptor access-mode query; POSIX materialise derives
# the mode from the descriptor flags and ignores the hint.
# Returns the token (positive), or a negative ENG_ code.
IV
_eng_handle_register(fd, class_name, mode_hint)
    IV fd
    const char *class_name
    const char *mode_hint
  CODE:
    RETVAL = (IV)eng_handle_register(aTHX_ (int)fd, class_name, mode_hint);
  OUTPUT:
    RETVAL

# _eng_handle_materialise(token)
# Consumes the token: duplicates the held descriptor for the
# caller and returns (code, fd, class, mode) - the mode derived
# from the held descriptor's flags at this moment ('r', 'w' or
# 'rw'; on Windows, whose CRT has no public access-mode query
# for a descriptor, the register-time mode hint is used instead).
# The entry is removed and its held duplicate closed either way
# once the token is found.
void
_eng_handle_materialise(token)
    IV token
  PREINIT:
    int fd = -1;
    int rc;
    char class_buf[256];
    char mode_buf[8];
  PPCODE:
    class_buf[0] = '\0';
    mode_buf[0] = '\0';
    rc = eng_handle_materialise(aTHX_ (long)token, &fd,
        class_buf, sizeof(class_buf), mode_buf, sizeof(mode_buf));
    EXTEND(SP, 4);
    PUSHs(sv_2mortal(newSViv(rc)));
    PUSHs(sv_2mortal(newSViv(fd)));
    PUSHs(sv_2mortal(newSVpv(class_buf, 0)));
    PUSHs(sv_2mortal(newSVpv(mode_buf, 0)));

# _eng_handle_drop(token)
# Removes the entry and closes its held duplicate without
# materialising: the exit for a registration whose value never
# reached a receiver, so entries cannot leak.
IV
_eng_handle_drop(token)
    IV token
  CODE:
    RETVAL = eng_handle_drop(aTHX_ (long)token);
  OUTPUT:
    RETVAL

# _eng_handle_count()
# How many handle entries the registry currently holds - the
# diagnostic read on the _eng_chan_snapshot pattern.
IV
_eng_handle_count()
  CODE:
    RETVAL = eng_handle_count(aTHX);
  OUTPUT:
    RETVAL

# _eng_chan_try_send(name, bytes)
# The non-blocking send choose() fires with: ENG_OK when the
# value was queued, ENG_WOULD_BLOCK when it cannot complete now,
# ENG_CLOSED_SEND on a closed channel.
IV
_eng_chan_try_send(name, bytes)
    const char *name
    SV *bytes
  CODE:
    {
        STRLEN len = 0;
        const char *data = SvPVbyte(bytes, len);
        RETVAL = eng_chan_try_send(aTHX_ name, data, (size_t)len);
    }
  OUTPUT:
    RETVAL

# _eng_chan_try_receive(name)
# The non-blocking receive: a list of the status (ENG_OK or
# ENG_WOULD_BLOCK) and the frozen bytes, or undef for the bytes
# on a closed, drained channel.
void
_eng_chan_try_receive(name)
    const char *name
  PPCODE:
    {
        char *data = NULL;
        size_t len = 0;
        int rc = eng_chan_try_receive(aTHX_ name, &data, &len);
        XPUSHs(sv_2mortal(newSViv(rc)));
        if (rc == ENG_OK && data) {
            XPUSHs(sv_2mortal(newSVpvn(data, (STRLEN)len)));
            eng_pool_free(data);
        }
        else {
            XPUSHs(sv_2mortal(newSVsv(&PL_sv_undef)));
        }
    }

# _eng_wg_add(name, delta)
# Moves a waitgroup counter: a list of the status (ENG_OK, or
# ENG_NEGATIVE when the move would take the counter below zero)
# and the counter after the move (unchanged on a refusal).
void
_eng_wg_add(name, delta)
    const char *name
    IV delta
  PPCODE:
    {
        long count = 0;
        int rc = eng_wg_add(aTHX_ name, (long)delta, &count);
        XPUSHs(sv_2mortal(newSViv(rc)));
        XPUSHs(sv_2mortal(newSViv(count)));
    }

# _eng_wg_wait(name)
# Blocks while the named waitgroup counter is above zero.
IV
_eng_wg_wait(name)
    const char *name
  CODE:
    RETVAL = eng_wg_wait(aTHX_ name);
  OUTPUT:
    RETVAL

# _eng_chan_recv_waiter(name, delta)
# Adjusts a channel's waiting-receiver count (choose stands as a
# waiting receiver on its receive-case channels while it waits).
void
_eng_chan_recv_waiter(name, delta)
    const char *name
    IV delta
  CODE:
    eng_chan_recv_waiter(aTHX_ name, (long)delta);

# _eng_ctx_create(name, parent, detached, deadline)
# Registers a context in the C registry. parent may be undef;
# deadline is epoch seconds (0 for none).
IV
_eng_ctx_create(name, parent, detached, deadline)
    const char *name
    SV *parent
    IV detached
    NV deadline
  CODE:
    RETVAL = eng_ctx_create(aTHX_ name,
                            SvOK(parent) ? SvPV_nolen(parent) : NULL,
                            (int)detached, (double)deadline);
  OUTPUT:
    RETVAL

# _eng_ctx_cancel(name, cause)
# Marks a context cancelled; the first cancel wins.
IV
_eng_ctx_cancel(name, cause)
    const char *name
    const char *cause
  CODE:
    RETVAL = eng_ctx_cancel(aTHX_ name, cause);
  OUTPUT:
    RETVAL

# _eng_ctx_err(name)
# The computed state of a context as a list: the state (0 live,
# 1 cancelled, 2 deadline), the cause or undef, the effective
# deadline and whether there is one.
void
_eng_ctx_err(name)
    const char *name
  PPCODE:
    {
        char *cause = NULL;
        double deadline = 0;
        int has = 0;
        int state = eng_ctx_err(aTHX_ name, &cause, &deadline, &has);
        XPUSHs(sv_2mortal(newSViv(state)));
        if (cause) {
            XPUSHs(sv_2mortal(newSVpv(cause, 0)));
            eng_pool_free(cause);
        }
        else {
            XPUSHs(sv_2mortal(newSVsv(&PL_sv_undef)));
        }
        XPUSHs(sv_2mortal(newSVnv(deadline)));
        XPUSHs(sv_2mortal(newSViv(has)));
    }

# _eng_ctx_set(name, key, bytes)
# Stores a frozen value under a key on one context.
IV
_eng_ctx_set(name, key, bytes)
    const char *name
    const char *key
    SV *bytes
  CODE:
    {
        STRLEN len = 0;
        const char *data = SvPVbyte(bytes, len);
        RETVAL = eng_ctx_set(aTHX_ name, key, data, (size_t)len);
    }
  OUTPUT:
    RETVAL

# _eng_ctx_get(name, key)
# Reads a value through the derivation chain: a list of a found
# flag and the frozen bytes (or undef).
void
_eng_ctx_get(name, key)
    const char *name
    const char *key
  PPCODE:
    {
        char *data = NULL;
        size_t len = 0;
        int found = eng_ctx_get(aTHX_ name, key, &data, &len);
        XPUSHs(sv_2mortal(newSViv(found)));
        if (found == 1 && data) {
            XPUSHs(sv_2mortal(newSVpvn(data, (STRLEN)len)));
            eng_pool_free(data);
        }
        else {
            XPUSHs(sv_2mortal(newSVsv(&PL_sv_undef)));
        }
    }
