#ifndef DEVELOPER_DASHBOARD_GOROUTINE_PROCESS_NATIVE_H
#define DEVELOPER_DASHBOARD_GOROUTINE_PROCESS_NATIVE_H

#include <stdlib.h>
#include <string.h>
#include <limits.h>
#ifdef _WIN32
#  include <windows.h>
#  include <io.h>
#  include <fcntl.h>
#else
#  include <spawn.h>
#  include <sys/types.h>
#  include <sys/wait.h>
#  include <signal.h>
#  include <errno.h>
#  include <fcntl.h>
#  include <unistd.h>
#  include <stdio.h>
extern char **environ;
#endif

static const char *dd_option_text(pTHX_ HV *options, const char *name) {
    SV **slot = hv_fetch(options, name, (I32)strlen(name), 0);
    if (slot == NULL || !SvOK(*slot)) return NULL;
    if (SvROK(*slot)) croak("GoRoutine process option '%s' must be a scalar", name);
    STRLEN len = 0;
    const char *text = SvPVbyte(*slot, len);
    if (memchr(text, '\0', len) != NULL)
        croak("GoRoutine process option '%s' contains a NUL byte", name);
    return text;
}

static int dd_option_flag(pTHX_ HV *options, const char *name) {
    SV **slot = hv_fetch(options, name, (I32)strlen(name), 0);
    if (slot == NULL || !SvOK(*slot)) return 0;
    if (SvROK(*slot)) croak("GoRoutine process option '%s' must be a scalar", name);
    return SvTRUE(*slot) ? 1 : 0;
}

/* The stdin pipe registry (issue 272 part 1): when a spawn
   takes the stdin_pipe option, the parent keeps the pipe's
   write end, held here against the child's pid, so the caller
   can write to the child's stdin after spawn and close the end
   to deliver end of input. The write end is created
   non-inheritable (and close-on-exec on POSIX), so no child
   ever inherits another producer's write end. The lock is a
   statically initialised mutex on both platforms, because
   spawns and writes can arrive from more than one engine
   routine. An entry carries a reference count: a writer
   acquires the entry and writes against it while the count
   holds the end open, and the close call unlinks the entry
   and closes the end at once only when no writer holds it -
   otherwise the last release closes it. An end can therefore
   never be closed, or its descriptor reused, under an
   in-flight write. */
#ifdef _WIN32
typedef HANDLE dd_stdin_end;
static SRWLOCK dd_stdin_lock = SRWLOCK_INIT;
#  define DD_STDIN_LOCK AcquireSRWLockExclusive(&dd_stdin_lock)
#  define DD_STDIN_UNLOCK ReleaseSRWLockExclusive(&dd_stdin_lock)
#else
typedef int dd_stdin_end;
#  include <pthread.h>
static pthread_mutex_t dd_stdin_lock = PTHREAD_MUTEX_INITIALIZER;
#  define DD_STDIN_LOCK pthread_mutex_lock(&dd_stdin_lock)
#  define DD_STDIN_UNLOCK pthread_mutex_unlock(&dd_stdin_lock)
#endif

typedef struct dd_stdin_entry {
    UV pid;
    dd_stdin_end end;
    long refs;
    int closing;
    struct dd_stdin_entry *next;
} dd_stdin_entry;

static dd_stdin_entry *dd_stdin_entries = NULL;

static void dd_stdin_close_end(dd_stdin_end end) {
#ifdef _WIN32
    CloseHandle(end);
#else
    close(end);
#endif
}

static void dd_stdin_register(UV pid, dd_stdin_end end) {
    dd_stdin_entry *entry = (dd_stdin_entry *)malloc(sizeof(dd_stdin_entry));
    if (entry == NULL) {
        dd_stdin_close_end(end);
        croak("out of memory registering a GoRoutine stdin pipe");
    }
    entry->pid = pid;
    entry->end = end;
    entry->refs = 0;
    entry->closing = 0;
    DD_STDIN_LOCK;
    entry->next = dd_stdin_entries;
    dd_stdin_entries = entry;
    DD_STDIN_UNLOCK;
}

static dd_stdin_entry *dd_stdin_acquire(UV pid) {
    dd_stdin_entry *found = NULL;
    DD_STDIN_LOCK;
    for (dd_stdin_entry *entry = dd_stdin_entries; entry != NULL; entry = entry->next) {
        if (entry->pid == pid) { entry->refs++; found = entry; break; }
    }
    DD_STDIN_UNLOCK;
    return found;
}

static void dd_stdin_release(dd_stdin_entry *entry) {
    int close_now = 0;
    DD_STDIN_LOCK;
    entry->refs--;
    if (entry->refs == 0 && entry->closing) close_now = 1;
    DD_STDIN_UNLOCK;
    if (close_now) {
        dd_stdin_close_end(entry->end);
        free(entry);
    }
}

static int dd_stdin_close(UV pid) {
    int found = 0;
    int close_now = 0;
    dd_stdin_end end = (dd_stdin_end)0;
    DD_STDIN_LOCK;
    dd_stdin_entry **link = &dd_stdin_entries;
    while (*link != NULL) {
        if ((*link)->pid == pid) {
            dd_stdin_entry *entry = *link;
            *link = entry->next;
            entry->closing = 1;
            end = entry->end;
            if (entry->refs == 0) {
                free(entry);
                close_now = 1;
            }
            found = 1;
            break;
        }
        link = &(*link)->next;
    }
    DD_STDIN_UNLOCK;
    if (close_now) dd_stdin_close_end(end);
    return found;
}

static char **dd_argv_from_av(pTHX_ AV *array, I32 *argc_out) {
    I32 last = av_len(array);
    if (last < 0) croak("GoRoutine spawn requires a non-empty argv array");
    if ((UV)last > (UV)(SIZE_MAX / sizeof(char *)) - 1)
        croak("GoRoutine argv array is too large");
    char **argv = (char **)calloc((size_t)last + 2, sizeof(char *));
    if (argv == NULL) croak("out of memory building GoRoutine argv");
    for (I32 index = 0; index <= last; ++index) {
        SV **slot = av_fetch(array, index, 0);
        if (slot == NULL || !SvOK(*slot) || SvROK(*slot)) {
            free(argv);
            croak("GoRoutine argv[%ld] must be a defined scalar", (long)index);
        }
        STRLEN len = 0;
        const char *text = SvPVbyte(*slot, len);
        if (memchr(text, '\0', len) != NULL) {
            free(argv);
            croak("GoRoutine argv[%ld] contains a NUL byte", (long)index);
        }
        argv[index] = (char *)text;
    }
    argv[last + 1] = NULL;
    *argc_out = last + 1;
    return argv;
}

#ifndef _WIN32
/* Frees a child environment built by dd_child_environment, including a
 * partially built one: the array is calloc-zeroed, so it is always
 * NULL-terminated at the first unfilled slot. It sits above the builder
 * because the builder frees its partial result before every croak. */
static void dd_child_environment_free(char **environment) {
    if (environment == NULL || environment == environ) return;
    for (size_t i = 0; environment[i] != NULL; ++i) free(environment[i]);
    free(environment);
}

static char **dd_child_environment(pTHX_ HV *options) {
    SV **slot = hv_fetch(options, "env", 3, 0);
    char **result;
    size_t count = 0;
    size_t capacity;

    if (slot == NULL) return environ;
    if (!SvROK(*slot) || SvTYPE(SvRV(*slot)) != SVt_PVHV)
        croak("GoRoutine process option 'env' must be a hash reference");

    while (environ[count] != NULL) ++count;
    capacity = count + (size_t)HvTOTALKEYS((HV *)SvRV(*slot)) + 1;
    result = (char **)calloc(capacity, sizeof(char *));
    if (result == NULL) croak("out of memory copying child environment");

    for (size_t i = 0; i < count; ++i) {
        result[i] = strdup(environ[i]);
        if (result[i] == NULL) {
            dd_child_environment_free(result);
            croak("out of memory copying child environment");
        }
    }

    HV *overrides = (HV *)SvRV(*slot);
    hv_iterinit(overrides);
    HE *entry;
    while ((entry = hv_iternext(overrides)) != NULL) {
        SV *key_sv = hv_iterkeysv(entry);
        SV *value_sv = hv_iterval(overrides, entry);
        STRLEN key_len = 0, value_len = 0;
        const char *key = SvPVbyte(key_sv, key_len);
        const char *value;
        if (key_len == 0 || memchr(key, '=', key_len) || memchr(key, '\0', key_len)) {
            dd_child_environment_free(result);
            croak("GoRoutine child environment keys must be non-empty and contain no '=' or NUL");
        }
        if (!SvOK(value_sv) || SvROK(value_sv)) {
            dd_child_environment_free(result);
            croak("GoRoutine child environment values must be defined scalars");
        }
        value = SvPVbyte(value_sv, value_len);
        if (memchr(value, '\0', value_len)) {
            dd_child_environment_free(result);
            croak("GoRoutine child environment values must not contain NUL");
        }

        char *assignment = (char *)malloc((size_t)key_len + (size_t)value_len + 2);
        if (assignment == NULL) {
            dd_child_environment_free(result);
            croak("out of memory preparing child environment override");
        }
        memcpy(assignment, key, key_len);
        assignment[key_len] = '=';
        memcpy(assignment + key_len + 1, value, value_len);
        assignment[key_len + value_len + 1] = '\0';

        size_t i;
        for (i = 0; i < count; ++i) {
            if (strncmp(result[i], key, key_len) == 0 && result[i][key_len] == '=') {
                free(result[i]);
                result[i] = assignment;
                break;
            }
        }
        if (i == count) result[count++] = assignment;
    }
    result[count] = NULL;
    return result;
}
#endif

#ifdef _WIN32
static char *dd_windows_command_line(pTHX_ char **argv, I32 argc) {
    size_t capacity = 1;
    for (I32 i = 0; i < argc; ++i) {
        size_t len = strlen(argv[i]);
        if (len > (SIZE_MAX - capacity - 4) / 2)
            croak("GoRoutine command line is too large");
        capacity += (len * 2) + 4;
    }
    char *line = (char *)malloc(capacity);
    if (line == NULL) croak("out of memory building GoRoutine command line");
    char *out = line;
    for (I32 i = 0; i < argc; ++i) {
        const char *arg = argv[i];
        int quote = *arg == '\0' || strpbrk(arg, " \t\n\v\"") != NULL;
        if (i) *out++ = ' ';
        if (quote) *out++ = '"';
        size_t slashes = 0;
        for (; *arg; ++arg) {
            if (*arg == '\\') {
                ++slashes;
                continue;
            }
            if (*arg == '"') {
                while (slashes--) { *out++ = '\\'; *out++ = '\\'; }
                *out++ = '\\';
                *out++ = '"';
                slashes = 0;
                continue;
            }
            while (slashes--) { *out++ = '\\'; }
            slashes = 0;
            *out++ = *arg;
        }
        if (quote) {
            while (slashes--) { *out++ = '\\'; *out++ = '\\'; }
            *out++ = '"';
        }
        else while (slashes--) { *out++ = '\\'; }
    }
    *out = '\0';
    return line;
}

static HANDLE dd_windows_redirect(const char *path, DWORD access) {
    if (path == NULL) return INVALID_HANDLE_VALUE;
    /* The redirect handle is handed to the child through STARTUPINFO, so
       it must be inheritable: CreateProcess with bInheritHandles only
       duplicates inheritable handles into the child. A NULL security
       attributes (the old code) creates a non-inheritable handle, so the
       child starts with no usable stdout/stderr and everything it prints
       vanishes, while the redirect files themselves are created empty. */
    SECURITY_ATTRIBUTES sa;
    sa.nLength = sizeof(sa);
    sa.lpSecurityDescriptor = NULL;
    sa.bInheritHandle = TRUE;
    return CreateFileA(path, access, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                       &sa, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
}

/* Close only the redirect handles this spawn actually opened. The
   stdin handle is the process standard handle when no stdin path was
   given and must not be closed, and a redirect handle is
   INVALID_HANDLE_VALUE when its path was not given or its open failed.
   The CreateProcessA failure block already closed all three; the
   earlier croak paths below must do the same, or the already-opened
   handles leak. (Q review 5979186129 on PR #82.) */
static void
dd_close_spawn_redirects(HANDLE child_in, HANDLE child_out, HANDLE child_err,
                         const char *stdin_path, const char *stdout_path, const char *stderr_path)
{
    if (stdin_path && child_in != INVALID_HANDLE_VALUE)
        CloseHandle(child_in);
    if (stdout_path && child_out != INVALID_HANDLE_VALUE)
        CloseHandle(child_out);
    if (stderr_path && child_err != INVALID_HANDLE_VALUE)
        CloseHandle(child_err);
}

/* The unguessable component of the stdin pipe's name: bytes from
   the platform's cryptographic generator, BCryptGenRandom, loaded
   on first use the way this project loads its crypto library
   elsewhere, so the build gains no new link dependency. A pipe
   name no local process can predict cannot be pre-created to
   block a spawn. Returns 1 when the buffer was filled, else 0. */
typedef long (WINAPI *dd_bcrypt_gen_random_fn)(void *, unsigned char *,
                                               unsigned long, unsigned long);
/* Both lazy-load statics are published and read through the
   Interlocked operations, which carry full barriers: volatile
   alone orders only the compiler, and on a weakly ordered target
   the tried flag could be observed before the pointer store is
   visible. The library handle is held in a static alongside the
   function pointer, so the loaded library stays accounted for;
   on the path where the symbol lookup fails the library is freed
   again at once. */
static volatile dd_bcrypt_gen_random_fn dd_bcrypt_gen_random = NULL;
static volatile LONG dd_bcrypt_gen_random_tried = 0;
static HMODULE dd_bcrypt_module = NULL;
/* The load is guarded by a lock of its own, never the stdin
   registry lock: it happens once, on the first spawn that needs
   a pipe name, and holding the registry-wide lock across it
   would couple that one-time delay into every concurrent write
   and close on the registry. */
static SRWLOCK dd_bcrypt_lock = SRWLOCK_INIT;

static int dd_pipe_name_random(unsigned char *buffer, unsigned long length) {
    dd_bcrypt_gen_random_fn generate;
    if (InterlockedCompareExchange(&dd_bcrypt_gen_random_tried, 0, 0) == 0) {
        /* The lazy load is guarded by its own lock, double-checked:
           the flag is published last, through InterlockedExchange,
           only after the pointer is published the same way, so a
           concurrent first use on any target observes either the
           unloaded state or the fully published pair, never a
           flag set with the pointer not yet visible. */
        AcquireSRWLockExclusive(&dd_bcrypt_lock);
        if (InterlockedCompareExchange(&dd_bcrypt_gen_random_tried, 0, 0) == 0) {
            HMODULE bcrypt = LoadLibraryA("bcrypt.dll");
            if (bcrypt) {
                dd_bcrypt_gen_random_fn loaded = (dd_bcrypt_gen_random_fn)
                    GetProcAddress(bcrypt, "BCryptGenRandom");
                if (loaded) {
                    dd_bcrypt_module = bcrypt;
                    InterlockedExchangePointer(
                        (PVOID volatile *)&dd_bcrypt_gen_random, (PVOID)loaded);
                }
                else {
                    FreeLibrary(bcrypt);
                }
            }
            InterlockedExchange(&dd_bcrypt_gen_random_tried, 1);
        }
        ReleaseSRWLockExclusive(&dd_bcrypt_lock);
    }
    generate = (dd_bcrypt_gen_random_fn)InterlockedCompareExchangePointer(
        (PVOID volatile *)&dd_bcrypt_gen_random, NULL, NULL);
    if (!generate) return 0;
    /* 0x02 is BCRYPT_USE_SYSTEM_PREFERRED_RNG, valid with a NULL
       algorithm handle; the call returns an NTSTATUS, 0 on success. */
    return generate(NULL, buffer, length, 0x02) == 0;
}

static UV dd_spawn_process(pTHX_ AV *argv_array, HV *options) {
    I32 argc = 0;
    char **argv = dd_argv_from_av(aTHX_ argv_array, &argc);
    char *line = dd_windows_command_line(aTHX_ argv, argc);
    const char *cwd = dd_option_text(aTHX_ options, "cwd");
    const char *stdout_path = dd_option_text(aTHX_ options, "stdout");
    const char *stderr_path = dd_option_text(aTHX_ options, "stderr");
    const char *stdin_path = dd_option_text(aTHX_ options, "stdin");
    int stdin_pipe = dd_option_flag(aTHX_ options, "stdin_pipe");
    STARTUPINFOA startup;
    PROCESS_INFORMATION process;
    /* As with the stdout/stderr redirects below, the stdin file handle
       must be inheritable or the child cannot read it. */
    SECURITY_ATTRIBUTES inherit_sa;
    inherit_sa.nLength = sizeof(inherit_sa);
    inherit_sa.lpSecurityDescriptor = NULL;
    inherit_sa.bInheritHandle = TRUE;
    /* The stdin_pipe shape (issue 272 part 1): the child's stdin
       is a pipe created here; the read end goes to the child and
       the write end, made non-inheritable so no other child can
       inherit it, is registered against the pid at the end of a
       successful spawn for write_stdin and close_stdin. */
    HANDLE pipe_read = NULL;
    HANDLE pipe_write = NULL;
    if (stdin_pipe) {
        /* The write end must be overlapped from birth: an
           anonymous pipe's handle cannot be reopened for
           overlapped use - the endpoint admits one open at a
           time and answers a reopen busy - so the pipe is a
           named pipe created in the shape write_stdin needs,
           under a name unique to this spawn and unguessable: the
           process id, a process-wide counter and the tick count
           make it unique, and sixteen bytes from the platform's
           cryptographic generator, hex encoded, make it
           unpredictable, so no local process can pre-create the
           name to block the spawn. The write end is created
           non-inheritable, so no other child can inherit it; the
           read end is opened inheritable and goes to the child
           as its stdin, as the anonymous pipe's read end did. */
        static volatile LONG dd_pipe_counter = 0;
        char pipe_name[160];
        char random_hex[33];
        unsigned char random_bytes[16];
        SECURITY_ATTRIBUTES write_sa;
        LONG sequence = InterlockedIncrement(&dd_pipe_counter);
        int index;
        if (!dd_pipe_name_random(random_bytes, sizeof(random_bytes))) {
            free(line); free(argv);
            croak("unable to draw randomness for the GoRoutine child stdin pipe name");
        }
        for (index = 0; index < 16; index++)
            snprintf(random_hex + index * 2, 3, "%02x", random_bytes[index]);
        random_hex[32] = '\0';
        /* The formatted name is checked, not assumed: on truncation
           the spawn fails closed rather than continuing with a
           shortened name whose unguessable component is cut down. */
        if (snprintf(pipe_name, sizeof(pipe_name),
                "\\\\.\\pipe\\d2-goroutine-stdin-%lu-%ld-%llu-%s",
                (unsigned long)GetCurrentProcessId(), (long)sequence,
                (unsigned long long)GetTickCount64(), random_hex)
            >= (int)sizeof(pipe_name)) {
            free(line); free(argv);
            croak("unable to format the GoRoutine child stdin pipe name");
        }
        write_sa.nLength = sizeof(write_sa);
        write_sa.lpSecurityDescriptor = NULL;
        write_sa.bInheritHandle = FALSE;
        /* The buffer is sized to the capacity the POSIX side
           presents by default (65536 bytes): a write larger than
           the buffer cannot complete while the child is not
           reading, so at the anonymous pipe's 4096 default an
           8192-byte write into an empty pipe came back as
           would-block with nothing accepted, where POSIX accepts
           it whole. At this size a write the pipe can hold is
           accepted whole, and would-block is reported only once
           the pipe is genuinely full. */
        pipe_write = CreateNamedPipeA(pipe_name,
            PIPE_ACCESS_OUTBOUND | FILE_FLAG_OVERLAPPED,
            PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT,
            1, 65536, 65536, 0, &write_sa);
        if (pipe_write == INVALID_HANDLE_VALUE) {
            DWORD error = GetLastError();
            free(line); free(argv);
            croak("unable to create GoRoutine child stdin pipe (Windows error %lu)", (unsigned long)error);
        }
        pipe_read = CreateFileA(pipe_name, GENERIC_READ,
            FILE_SHARE_READ | FILE_SHARE_WRITE, &inherit_sa,
            OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
        if (pipe_read == INVALID_HANDLE_VALUE) {
            DWORD error = GetLastError();
            CloseHandle(pipe_write);
            free(line); free(argv);
            croak("unable to open GoRoutine child stdin pipe read end (Windows error %lu)", (unsigned long)error);
        }
        /* The read end is already open, so the connect completes
           at once; ERROR_PIPE_CONNECTED is the success shape for
           a client that arrived before the connect call. */
        if (!ConnectNamedPipe(pipe_write, NULL)) {
            /* The error is captured once, on the call's return: a
               second GetLastError read for the croak could report
               a stale code. ERROR_PIPE_CONNECTED is success here. */
            DWORD error = GetLastError();
            if (error != ERROR_PIPE_CONNECTED) {
                CloseHandle(pipe_read); CloseHandle(pipe_write);
                free(line); free(argv);
                croak("unable to connect GoRoutine child stdin pipe (Windows error %lu)", (unsigned long)error);
            }
        }
    }
    HANDLE child_in = stdin_pipe ? pipe_read
        : stdin_path ? CreateFileA(stdin_path, GENERIC_READ,
        FILE_SHARE_READ | FILE_SHARE_WRITE, &inherit_sa, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL)
        : GetStdHandle(STD_INPUT_HANDLE);
    HANDLE child_out = dd_windows_redirect(stdout_path, GENERIC_WRITE);
    HANDLE child_err = dd_windows_redirect(stderr_path, GENERIC_WRITE);
    if (stdin_path && child_in == INVALID_HANDLE_VALUE) {
        DWORD error = GetLastError();
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path, stdout_path, stderr_path);
        free(line); free(argv);
        croak("unable to open GoRoutine child stdin (Windows error %lu)", (unsigned long)error);
    }
    if (stdout_path && child_out == INVALID_HANDLE_VALUE) {
        DWORD error = GetLastError();
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path, stdout_path, stderr_path);
        if (stdin_pipe) { CloseHandle(pipe_read); CloseHandle(pipe_write); }
        free(line); free(argv);
        croak("unable to open GoRoutine child stdout (Windows error %lu)", (unsigned long)error);
    }
    if (stderr_path && child_err == INVALID_HANDLE_VALUE) {
        DWORD error = GetLastError();
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path, stdout_path, stderr_path);
        if (stdin_pipe) { CloseHandle(pipe_read); CloseHandle(pipe_write); }
        free(line); free(argv);
        croak("unable to open GoRoutine child stderr (Windows error %lu)", (unsigned long)error);
    }
    if (stdout_path && SetFilePointer(child_out, 0, NULL, FILE_END) == INVALID_SET_FILE_POINTER
        && GetLastError() != NO_ERROR) {
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path, stdout_path, stderr_path);
        if (stdin_pipe) { CloseHandle(pipe_read); CloseHandle(pipe_write); }
        free(line); free(argv);
        croak("unable to seek GoRoutine child stdout");
    }
    if (stderr_path && SetFilePointer(child_err, 0, NULL, FILE_END) == INVALID_SET_FILE_POINTER
        && GetLastError() != NO_ERROR) {
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path, stdout_path, stderr_path);
        if (stdin_pipe) { CloseHandle(pipe_read); CloseHandle(pipe_write); }
        free(line); free(argv);
        croak("unable to seek GoRoutine child stderr");
    }
    ZeroMemory(&startup, sizeof(startup));
    ZeroMemory(&process, sizeof(process));
    startup.cb = sizeof(startup);
    startup.dwFlags = STARTF_USESTDHANDLES;
    startup.hStdInput = child_in;
    startup.hStdOutput = stdout_path ? child_out : GetStdHandle(STD_OUTPUT_HANDLE);
    startup.hStdError = stderr_path ? child_err : GetStdHandle(STD_ERROR_HANDLE);
    if (!CreateProcessA(NULL, line, NULL, NULL, TRUE, CREATE_NO_WINDOW,
                        NULL, cwd, &startup, &process)) {
        DWORD error = GetLastError();
        dd_close_spawn_redirects(child_in, child_out, child_err,
            stdin_path, stdout_path, stderr_path);
        if (stdin_pipe) { CloseHandle(pipe_read); CloseHandle(pipe_write); }
        free(line); free(argv);
        croak("unable to create GoRoutine child process (Windows error %lu)", (unsigned long)error);
    }
    CloseHandle(process.hThread);
    CloseHandle(process.hProcess);
    if (stdin_path || stdin_pipe) CloseHandle(child_in);
    if (stdout_path) CloseHandle(child_out);
    if (stderr_path) CloseHandle(child_err);
    if (stdin_pipe) dd_stdin_register((UV)process.dwProcessId, pipe_write);
    free(line); free(argv);
    return (UV)process.dwProcessId;
}
#else

static UV dd_spawn_process(pTHX_ AV *argv_array, HV *options) {
    I32 argc = 0;
    char **argv = dd_argv_from_av(aTHX_ argv_array, &argc);
    const char *cwd = dd_option_text(aTHX_ options, "cwd");
    const char *stdout_path = dd_option_text(aTHX_ options, "stdout");
    const char *stderr_path = dd_option_text(aTHX_ options, "stderr");
    const char *stdin_path = dd_option_text(aTHX_ options, "stdin");
    int stdin_pipe = dd_option_flag(aTHX_ options, "stdin_pipe");
    char **child_env = dd_child_environment(aTHX_ options);
    posix_spawn_file_actions_t actions;
    posix_spawnattr_t attributes;
    posix_spawnattr_t *attributes_ptr = NULL;
    int attributes_initialized = 0;
    int process_group = 0;
    SV **group_slot = hv_fetch(options, "process_group", 13, 0);
    if (group_slot != NULL && SvOK(*group_slot)) process_group = SvTRUE(*group_slot) ? 1 : 0;
    /* The stdin_pipe shape (issue 272 part 1): the child's stdin
       is a pipe created here; the read end is duplicated onto the
       child's stdin by the file actions, and the write end -
       nonblocking, so a caller never waits on a full pipe, and
       close-on-exec, so no other child inherits it - is
       registered against the pid after a successful spawn for
       write_stdin and close_stdin. */
    int pipe_fds[2] = { -1, -1 };
    if (stdin_pipe) {
        if (pipe(pipe_fds) != 0) {
            int error = errno;
            dd_child_environment_free(child_env); free(argv);
            croak("unable to create GoRoutine child stdin pipe: %s", strerror(error));
        }
        /* Both ends must sit above descriptor 2 before the file
           actions are built: a parent whose own standard
           descriptors are closed can be handed 0, 1 or 2 by
           pipe(), and an end sitting on a standard descriptor
           would be closed by the actions' own addclose steps
           after the dup onto the child's stdin. */
        for (int i = 0; i < 2; i++) {
            if (pipe_fds[i] < 3) {
                int raised = fcntl(pipe_fds[i], F_DUPFD, 3);
                if (raised < 0) {
                    int error = errno;
                    close(pipe_fds[0]); close(pipe_fds[1]);
                    dd_child_environment_free(child_env); free(argv);
                    croak("unable to raise GoRoutine child stdin pipe descriptor: %s", strerror(error));
                }
                close(pipe_fds[i]);
                pipe_fds[i] = raised;
            }
        }
        if (fcntl(pipe_fds[0], F_SETFD, FD_CLOEXEC) < 0
            || fcntl(pipe_fds[1], F_SETFD, FD_CLOEXEC) < 0) {
            int error = errno;
            close(pipe_fds[0]); close(pipe_fds[1]);
            dd_child_environment_free(child_env); free(argv);
            croak("unable to set GoRoutine child stdin pipe close-on-exec: %s", strerror(error));
        }
        int flags = fcntl(pipe_fds[1], F_GETFL, 0);
        if (flags < 0 || fcntl(pipe_fds[1], F_SETFL, flags | O_NONBLOCK) < 0) {
            int error = errno;
            close(pipe_fds[0]); close(pipe_fds[1]);
            dd_child_environment_free(child_env); free(argv);
            croak("unable to set GoRoutine child stdin pipe non-blocking: %s", strerror(error));
        }
    }
    int rc = posix_spawn_file_actions_init(&actions);
    if (rc != 0) { if (pipe_fds[0] >= 0) { close(pipe_fds[0]); close(pipe_fds[1]); } dd_child_environment_free(child_env); free(argv); croak("unable to initialise GoRoutine process actions: %s", strerror(rc)); }
    if (stdin_path) rc = posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, stdin_path, O_RDONLY, 0);
    if (rc == 0 && stdin_pipe) {
        rc = posix_spawn_file_actions_adddup2(&actions, pipe_fds[0], STDIN_FILENO);
        if (rc == 0) rc = posix_spawn_file_actions_addclose(&actions, pipe_fds[0]);
        if (rc == 0) rc = posix_spawn_file_actions_addclose(&actions, pipe_fds[1]);
    }
    if (rc == 0 && stdout_path) rc = posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, stdout_path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (rc == 0 && stderr_path) rc = posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, stderr_path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (rc != 0) {
        if (pipe_fds[0] >= 0) { close(pipe_fds[0]); close(pipe_fds[1]); }
            posix_spawn_file_actions_destroy(&actions); dd_child_environment_free(child_env); free(argv);
        croak("unable to configure GoRoutine child file actions: %s", strerror(rc));
    }
    if (process_group) {
        short flags = POSIX_SPAWN_SETPGROUP;
        rc = posix_spawnattr_init(&attributes);
        if (rc == 0) attributes_initialized = 1;
        if (rc == 0) rc = posix_spawnattr_setflags(&attributes, flags);
        if (rc == 0) rc = posix_spawnattr_setpgroup(&attributes, 0);
        if (rc != 0) {
            if (attributes_initialized) posix_spawnattr_destroy(&attributes);
            if (pipe_fds[0] >= 0) { close(pipe_fds[0]); close(pipe_fds[1]); }
            posix_spawn_file_actions_destroy(&actions); dd_child_environment_free(child_env); free(argv);
            croak("unable to configure GoRoutine child process group: %s", strerror(rc));
        }
        attributes_ptr = &attributes;
    }
    char **child_argv = argv;
    char **wrapped_argv = NULL;
    if (cwd && *cwd) {
#if defined(__GLIBC__) || defined(__APPLE__)
        rc = posix_spawn_file_actions_addchdir_np(&actions, cwd);
        if (rc != 0) {
            if (pipe_fds[0] >= 0) { close(pipe_fds[0]); close(pipe_fds[1]); }
            posix_spawn_file_actions_destroy(&actions); dd_child_environment_free(child_env); free(argv);
            croak("unable to set GoRoutine child working directory: %s", strerror(rc));
        }
#else
        static char chdir_script[] = "cd \"$1\" || exit; shift; exec \"$@\"";
        wrapped_argv = (char **)calloc((size_t)argc + 5, sizeof(char *));
        if (wrapped_argv == NULL) {
            if (pipe_fds[0] >= 0) { close(pipe_fds[0]); close(pipe_fds[1]); }
            posix_spawn_file_actions_destroy(&actions); dd_child_environment_free(child_env); free(argv);
            croak("out of memory preparing GoRoutine child working directory");
        }
        wrapped_argv[0] = (char *)"/bin/sh";
        wrapped_argv[1] = (char *)"-c";
        wrapped_argv[2] = chdir_script;
        wrapped_argv[3] = (char *)"goroutine-spawn";
        wrapped_argv[4] = (char *)cwd;
        for (I32 i = 0; i < argc; ++i) wrapped_argv[i + 5] = argv[i];
        child_argv = wrapped_argv;
#endif
    }
    pid_t pid = 0;
    rc = posix_spawnp(&pid, child_argv[0], &actions, attributes_ptr, child_argv, child_env);
    if (attributes_ptr != NULL) posix_spawnattr_destroy(attributes_ptr);
    posix_spawn_file_actions_destroy(&actions);
    free(wrapped_argv);
    free(argv);
    dd_child_environment_free(child_env);
    if (pipe_fds[0] >= 0) {
        close(pipe_fds[0]);
        if (rc == 0) dd_stdin_register((UV)pid, pipe_fds[1]);
        else close(pipe_fds[1]);
    }
    if (rc != 0) croak("unable to spawn GoRoutine child process: %s", strerror(rc));
    return (UV)pid;
}
#endif



#endif

