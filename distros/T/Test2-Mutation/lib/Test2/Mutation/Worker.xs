/*
 * Changes ops in memory, and forks where a change first makes a difference.
 *
 * Each op that can be changed is a point. Its op_ppaddr is replaced by pp_point, which behaves as
 * the op itself, until it is reached with operands for which a mutation gives another result. Then
 * the process forks: the child goes on with the mutation, up to the end of the test file, and tells
 * whether a test has noticed. Meanwhile the parent waits. Then it goes on without the mutation.
 *
 * docs/design.md tells more.
 */
#define PERL_NO_GET_CONTEXT
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"

#include <poll.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>

#ifdef PERL_RC_STACK
#  error "Test2::Mutation does not support a Perl built with PERL_RC_STACK"
#endif

enum { MAX_CHOICES = 3, KEPT_FDS = 1024, ENOUGH_VISITS = 100000 };

/* What a mutation does. Otherwise it is the type of another op. */
enum { NEGATE = -1, NEVER = -2 };

/* What a mutant writes to its parent */
enum { SURVIVED = 'S', FAILED = 'F', ENDLESS = 'E' };

enum { UNKNOWN = -1 };

typedef struct {
    OP  *op;
    OP  *next;                      /* op_next, before the optimizer */
    U16  type;
    pid_t owner;                    /* the process that has compiled it */
    bool reached;
    int  count;                     /* of choices, 0 as long as they are not known */
    /* Of a run without mutations: how often it is reached, and the last subtest that does. It is UNKNOWN
     * when it is also reached outside of the subtests. */
    IV   visits;
    int  last_subtest;
    /* "matters" once it has made a difference in a run without mutations */
    struct { int what; IV number; bool done, blocked, matters; } choices[MAX_CHOICES];
} point_t;

static point_t *points;
static Size_t   point_count, point_room;
static UV      *slots;              /* from the address of an op to the last point there, plus 1 */
static UV       slot_count;
static bool     collecting;
static pid_t    parent;             /* the process of the test file, which the mutants start from */
static pid_t    original;           /* the one that the test has started in */
static bool     is_mutant;
static pid_t    mutant;             /* the process with the mutation, and not the ones that it starts */
static int      current;            /* in a mutant: what it does */
static int      verdict_end = -1;   /* in a mutant: where it tells what the tests say */
static volatile sig_atomic_t running, stopped_by;   /* the mutant that the parent waits for */
static bool is_stopping;
static bool is_recording;           /* what happens without mutations */
/* Shared with the other processes that try mutants at the same time. Each test file has two rows, with a byte for each
 * mutant: whether one of its processes has taken it, and whether it was noticed there. */
static char *marks;
static bool *is_own;                /* for each mutant, whether this process has taken it */
static Size_t mark_count, mark_rows, own_row;
static bool can_split;              /* the first mutant may start from here, see split() */
static int  subtest;                /* how many there were, without the ones inside of others */
static bool is_in_subtest;
static IV   visits_left;            /* in a mutant: until it is taken for endless, or UNKNOWN */
static int  last_subtest;           /* in a mutant: the one after which nothing can change, or UNKNOWN */
static char    *report_path;
static struct stat output;          /* where the test writes to, unless it has something else in mind */
static IV       cpu_limit, wall_limit;  /* in milliseconds */
static IV       recorder_limit;     /* the same */
static peep_t   previous_peep;

/* An op may run millions of times, and on Linux it takes longer to ask the system for the number of the process than
 * to run the op. So it is kept in memory that the system clears in a new process, however that has started. */
static pid_t *known_process;

static void remember_process(void) {
#ifdef MADV_WIPEONFORK
    const size_t size = (size_t)sysconf(_SC_PAGESIZE);
    void *page = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (page == MAP_FAILED) return;
    /* Some emulators accept any advice, and ignore it */
    if (madvise(page, size, -1) == 0 || madvise(page, size, MADV_WIPEONFORK) != 0) munmap(page, size);
    else known_process = (pid_t *)page;
#endif
}

static pid_t this_process(void) {
    if (!known_process) return getpid();
    if (!*known_process) *known_process = getpid();
    return *known_process;
}

/* ---- Points ---- */

static UV *slot_of(const OP *op) {
    UV i = (UV)(((PTR2UV(op) >> 3) * UINT64_C(11400714819323198485)) >> 32) & (slot_count - 1);
    while (slots[i] && points[slots[i] - 1].op != op) i = (i + 1) & (slot_count - 1);
    return &slots[i];
}

static void add_point(OP *op) {
    point_t *point;
    if (point_count == point_room) { point_room = point_room ? point_room * 2 : 256; Renew(points, point_room, point_t); }
    point = &points[point_count++];
    Zero(point, 1, point_t);
    point->op = op; point->next = op->op_next; point->type = op->op_type;
    point->owner = this_process();
    point->visits = point->last_subtest = UNKNOWN;
    if (point_count * 2 >= slot_count) {
        Size_t i;
        slot_count = slot_count ? slot_count * 2 : 1024;
        Safefree(slots); Newxz(slots, slot_count, UV);
        for (i = 0; i < point_count; i++) *slot_of(points[i].op) = i + 1;
    }
    /* Perl may have freed an op of the same address: the last one counts */
    else *slot_of(op) = point_count;
}

static bool is_comparison(int type) {
    switch (type) {
        case OP_EQ: case OP_NE: case OP_LT: case OP_LE: case OP_GT: case OP_GE:
        case OP_I_EQ: case OP_I_NE: case OP_I_LT: case OP_I_LE: case OP_I_GT: case OP_I_GE:
        case OP_SEQ: case OP_SNE: case OP_SLT: case OP_SLE: case OP_SGT: case OP_SGE: return TRUE;
    }
    return FALSE;
}

static bool is_logic(int type) { return type == OP_AND || type == OP_OR || type == OP_DOR; }

static bool can_change(int type) {
    switch (type) {
        case OP_ADD: case OP_SUBTRACT: case OP_MULTIPLY: case OP_DIVIDE: case OP_MODULO: case OP_POW:
        case OP_I_ADD: case OP_I_SUBTRACT: case OP_I_MULTIPLY: case OP_I_DIVIDE: case OP_I_MODULO:
        case OP_ANDASSIGN: case OP_ORASSIGN: case OP_DORASSIGN: case OP_COND_EXPR: return TRUE;
    }
    return is_comparison(type) || is_logic(type);
}

static void collect(pTHX_ OP *op) {
    if (can_change(op->op_type)) add_point(op);
    if (op->op_flags & OPf_KIDS) { OP *kid; for (kid = cUNOPx(op)->op_first; kid; kid = OpSIBLING(kid)) collect(aTHX_ kid); }
}

static OP *pp_point(pTHX);

/* Perl calls this for each sub, once it is compiled and linked. */
static void on_peep(pTHX_ OP *start) {
    const Size_t from = point_count;
    Size_t i;
    /* BEGIN and use run at once and are gone */
    if (start && collecting && !(PL_compcv && CvSPECIAL(PL_compcv))) {
        OP *root = start, *up;
        while ((up = op_parent(root))) root = up;
        if (root->op_type == OP_LEAVESUB || root->op_type == OP_LEAVESUBLV) collect(aTHX_ root);
    }
    previous_peep(aTHX_ start);
    for (i = from; i < point_count; i++) {
        point_t *point = &points[i];
        if (point->op->op_type != point->type) continue; /* optimized away */
        /* In "$x && $y || $z" the optimizer lets a false $x jump over the "||", which is only right as
         * long as nobody changes it. */
        if (is_logic(point->type)) point->op->op_next = point->next;
        point->op->op_ppaddr = pp_point;
    }
}

/* ---- Running ---- */

static void report(const char *format, ...) {
    va_list arguments;
    FILE *out = fopen(report_path, "a");
    if (!out) return;
    va_start(arguments, format);
    vfprintf(out, format, arguments);
    va_end(arguments);
    fclose(out);
}

/* Numbers and strings can be compared twice. Objects cannot, nor what gives a warning. */
static bool is_plain(pTHX_ SV *sv, bool as_number) {
    if (!SvOK(sv) || SvROK(sv) || SvGMAGICAL(sv)) return FALSE;
    return !as_number || SvNIOK(sv) || looks_like_number(sv);
}

static bool compare(pTHX_ OP *op, int type, SV **sp, SV *left, SV *right) {
    bool result;
    const U16 kept = op->op_type;
    op->op_type = type;
    PL_stack_sp = sp; sp[-1] = left; sp[0] = right;
    PL_ppaddr[type](aTHX);
    result = SvTRUE(*PL_stack_sp);
    op->op_type = kept;
    PL_stack_sp = sp; sp[-1] = left; sp[0] = right;
    return result;
}

/* Whether the mutation makes a difference, now that the op is about to run */
static bool differs(pTHX_ const point_t *point, int what) {
    SV **sp = PL_stack_sp;
    if (what == NEVER) return !is_plain(aTHX_ *sp, FALSE) || cBOOL(SvTRUE_nomg_NN(*sp)) == (point->type == OP_AND);
    if (what >= 0 && is_comparison(point->type)) {
        SV *left = sp[-1], *right = sp[0];
        const bool as_number = point->type < OP_SLT || point->type > OP_SNE;
        if (!is_plain(aTHX_ left, as_number) || !is_plain(aTHX_ right, as_number)) return TRUE;
        return compare(aTHX_ point->op, what, sp, left, right) != compare(aTHX_ point->op, point->type, sp, left, right);
    }
    return TRUE;
}

static void tell(char verdict) {
    while (write(verdict_end, &verdict, 1) < 0 && errno == EINTR) ;
}

/* The op that a mutant has changed. For a condition it is the operand, and not the op. */
static OP *pp_mutated(pTHX) {
    /* A loop that never ends is found by counting, long before the clock would. In a process that the test has
     * started the number means nothing: nobody has counted there without the mutation. */
    if (visits_left != UNKNOWN && visits_left-- == 0) {
        if (this_process() == mutant) { tell(ENDLESS); _exit(1); }
        visits_left = UNKNOWN;
    }
    if (current < 0) {
        const bool is_true = current == NEGATE ? !SvTRUE(*PL_stack_sp) : PL_op->op_type != OP_AND;
        *PL_stack_sp = boolSV(is_true);
    }
    return PL_ppaddr[PL_op->op_type](aTHX);
}

/* Test2 compares $$ with the process that a subtest, a hub or itself has started in, and gives up when
 * it is another one. It has to take the mutant, or the recorder, for its parent. All the others need the real one: they
 * may send a signal to it, or leave alone what the parent will remove. */
static pid_t  disguised;
static MGVTBL process_number;

static GV *process_number_gv;

static bool is_in(const char *package, const char *parent_package) {
    const size_t length = strlen(parent_package);
    return strnEQ(package, parent_package, length) && (!package[length] || strnEQ(package + length, "::", 2));
}

static bool mentions_process_number(pTHX_ const OP *op) {
    if ((op->op_type == OP_GVSV || op->op_type == OP_GV) && cGVOPx_gv(op) == process_number_gv) return TRUE;
    if (op->op_flags & OPf_KIDS) {
        const OP *kid;
        for (kid = cUNOPx(op)->op_first; kid; kid = OpSIBLING(kid)) if (mentions_process_number(aTHX_ kid)) return TRUE;
    }
    return FALSE;
}

/* Whether the running statement is one of those that compare. "is $$, 1" also reads it in Test::Builder,
 * but as an argument. */
static bool is_comparing_processes(pTHX) {
    static const char *const packages[] = { "Test::Builder", "Test2::API", "Test2::AsyncSubtest", "Test2::Hub", "Test2::IPC", "Test2::Workflow" };
    const char *package = CopSTASHPV(PL_curcop);
    const OP *statement = PL_curcop == &PL_compiling ? NULL : OpSIBLING((const OP *)PL_curcop);
    int i;
    if (!package || !statement) return FALSE;
    for (i = 0; i < (int)C_ARRAY_LENGTH(packages); i++) if (is_in(package, packages[i])) return mentions_process_number(aTHX_ statement);
    return FALSE;
}

static int get_process_number(pTHX_ SV *sv, MAGIC *mg) {
    const int result = PL_magic_vtables[want_vtbl_sv].svt_get(aTHX_ sv, mg);
    if (this_process() == disguised && is_comparing_processes(aTHX)) sv_setiv(sv, (IV)original);
    return result;
}

static void hide_process(pTHX) {
    MAGIC *magic;
    process_number_gv = gv_fetchpvs("$", GV_ADD, SVt_PV);
    magic = mg_find(GvSV(process_number_gv), PERL_MAGIC_sv);
    if (!magic) croak("Test2::Mutation: $$ is not magical");
    disguised = this_process();
    process_number = PL_magic_vtables[want_vtbl_sv];
    process_number.svt_get = get_process_number;
    magic->mg_virtual = &process_number;
}

/* Calls a function of Worker.pm between two ops */
static bool call_worker(pTHX_ const char *name, NV first, NV second) {
    bool result;
    OP *op = PL_op;
    dSP;
    ENTER; SAVETMPS;
    PUSHSTACKi(PERLSI_REQUIRE);
    PUSHMARK(SP); mXPUSHn(first); mXPUSHn(second); PUTBACK;
    call_pv(name, G_SCALAR);
    SPAGAIN; result = SvTRUEx(POPs); PUTBACK;
    POPSTACK;
    FREETMPS; LEAVE;
    PL_op = op;
    return result;
}

static void become_mutant(pTHX_ const point_t *point, int what) {
    struct itimerval limit;
    OP *op = point->op;
    visits_left  = point->visits == UNKNOWN ? UNKNOWN : ENOUGH_VISITS + 100 * point->visits;
    last_subtest = point->last_subtest;
    is_mutant = TRUE;
    mutant = this_process();
    current = what;
    Zero(&limit, 1, struct itimerval);
    limit.it_value.tv_sec = cpu_limit / 1000; limit.it_value.tv_usec = (cpu_limit % 1000) * 1000;
    setitimer(ITIMER_VIRTUAL, &limit, NULL); /* not the clock of alarm, which the tests may use */

    hide_process(aTHX);
    call_worker(aTHX_ "Test2::Mutation::Worker::_in_mutant", 0, 0);

    if (what >= 0) op->op_type = what;
    op->op_ppaddr = pp_mutated;
}

static IV elapsed_since(const struct timeval *start) {
    struct timeval now;
    gettimeofday(&now, NULL);
    return (now.tv_sec - start->tv_sec) * 1000 + (now.tv_usec - start->tv_usec) / 1000;
}

/* The mutant has a process group of its own, with all that it starts. So Ctrl-C does not reach it. */
static void on_stop(int signal) {
    if (running) kill(-running, SIGKILL);
    stopped_by = signal;
}

static void end_all(pid_t child) {
    int status;
    kill(-child, SIGKILL); kill(child, SIGKILL);
    while (waitpid(child, &status, 0) < 0 && errno == EINTR) ;
}

/* Reads what is there, without waiting for more. Returns whether the other end is closed. A process that the mutant has
 * started may write, too, and one FAILED is enough. */
static bool read_verdict(int pipe_end, char *verdict) {
    char got;
    while (1) {
        const ssize_t length = read(pipe_end, &got, 1);
        if (length == 0) return TRUE;
        if (length < 0 && errno != EINTR) return FALSE;
        if (length == 1 && *verdict != FAILED) *verdict = got;
    }
}

/* What to call a mutant that does not have to go on, or NULL */
static const char *early_result(char verdict, struct timeval *start) {
    if (verdict == FAILED || stopped_by) return "killed";
    if (verdict == ENDLESS || elapsed_since(start) >= wall_limit) return "timeout";
    return NULL;
}

/* What to call a mutant that has ended. It writes SURVIVED at the end of a test that has passed. Anything else is a
 * failure: it may also run another program, which would end with a success. */
static const char *final_result(char verdict, int status) {
    if (verdict == ENDLESS || (WIFSIGNALED(status) && WTERMSIG(status) == SIGVTALRM)) return "timeout";
    return verdict == SURVIVED ? "survived" : "killed";
}

/* Waits for the child, or stops it */
static const char *result_of(pid_t child, int pipe_end) {
    struct pollfd wanted;
    struct timeval start;
    int status = 0;
    char verdict = 0;
    bool is_closed = FALSE;
    wanted.fd = pipe_end; wanted.events = POLLIN; wanted.revents = 0;
    gettimeofday(&start, NULL);
    while (1) {
        const pid_t ended = waitpid(child, &status, WNOHANG);
        const char *early;
        if (!is_closed && (wanted.revents || ended == child)) is_closed = read_verdict(pipe_end, &verdict);
        if (ended == child) break;
        early = early_result(verdict, &start);
        if (early) { end_all(child); return early; }
        if (is_closed || verdict) poll(NULL, 0, 1);
        else { wanted.revents = 0; poll(&wanted, 1, 50); }
    }
    kill(-child, SIGKILL); /* what it has started, and did not wait for */
    return final_result(verdict, status);
}

/* A mutant could not wait for the processes that the test has started, as they are not its own */
static bool has_children(void) {
    siginfo_t info;
    bool result;
    dSAVE_ERRNO;
    result = waitid(P_ALL, 0, &info, WEXITED | WNOHANG | WNOWAIT) == 0 || errno != ECHILD;
    RESTORE_ERRNO;
    return result;
}

/* What a child would change, or have changed, for its parent */
typedef struct {
    int ends[2];                        /* the pipe between them */
    off_t places[KEPT_FDS];
    struct sigaction child, stops[3];
    struct itimerval alarm;
    sigset_t mask;
} kept_t;

static const int stops[] = { SIGINT, SIGTERM, SIGHUP };

/* In the child, and in the parent once that has ended */
static void put_back(const kept_t *kept, bool is_child) {
    int fd, i;
    if (!is_child) {
        running = 0;
        for (fd = 0; fd < KEPT_FDS; fd++) if (fd != kept->ends[0] && kept->places[fd] >= 0) lseek(fd, kept->places[fd], SEEK_SET);
        close(kept->ends[0]);
    }
    sigaction(SIGCHLD, &kept->child, NULL);
    for (i = 0; i < (int)C_ARRAY_LENGTH(stops); i++) sigaction(stops[i], &kept->stops[i], NULL);
    sigprocmask(SIG_SETMASK, &kept->mask, NULL);
    setitimer(ITIMER_REAL, &kept->alarm, NULL);
    if (stopped_by) {
        const int signal = stopped_by;
        stopped_by = 0;
        raise(signal);
        /* The test goes on, but whoever has sent it does not want more mutants */
        is_stopping = TRUE;
        report("error\tit went on after a signal to stop\n");
    }
}

/* Returns what fork does */
static pid_t start_child(pTHX_ kept_t *kept) {
    struct sigaction normal, stop;
    struct itimerval no_alarm;
    sigset_t stop_mask;
    int fd, i;
    pid_t child;

    PERL_FLUSHALL_FOR_CHILD;
    if (pipe(kept->ends) != 0) { report("error\tpipe: %s\n", strerror(errno)); return -1; }
    fcntl(kept->ends[0], F_SETFL, O_NONBLOCK);
    fcntl(kept->ends[0], F_SETFD, FD_CLOEXEC); fcntl(kept->ends[1], F_SETFD, FD_CLOEXEC);
    /* The child shares the position of the open files, and may read them */
    for (fd = 0; fd < KEPT_FDS; fd++) kept->places[fd] = lseek(fd, 0, SEEK_CUR);
    /* A child does not get the alarm of the test, and the parent does not want it while it waits */
    Zero(&no_alarm, 1, struct itimerval);
    setitimer(ITIMER_REAL, &no_alarm, &kept->alarm);
    /* The test may have its own idea of what to do when a child ends */
    Zero(&normal, 1, struct sigaction);
    normal.sa_handler = SIG_DFL; sigemptyset(&normal.sa_mask);
    sigaction(SIGCHLD, &normal, &kept->child);
    Zero(&stop, 1, struct sigaction);
    stop.sa_handler = on_stop; sigemptyset(&stop.sa_mask);
    sigemptyset(&stop_mask);
    for (i = 0; i < (int)C_ARRAY_LENGTH(stops); i++) { sigaction(stops[i], &stop, &kept->stops[i]); sigaddset(&stop_mask, stops[i]); }
    /* The test may have blocked them */
    sigprocmask(SIG_UNBLOCK, &stop_mask, &kept->mask);

    child = fork();
    if (child == 0) setpgid(0, 0);
    else if (child > 0) { setpgid(child, child); running = child; } /* whoever is first */
    close(kept->ends[child == 0 ? 0 : 1]);
    if (child < 0) { report("error\tfork: %s\n", strerror(errno)); put_back(kept, FALSE); }
    return child;
}

/* Nobody wants to read what a mutant writes. Test2 has copies of STDOUT and STDERR. What the test has opened itself
 * stays as it is, as it may look there. */
static void silence(const kept_t *kept) {
    const int null = open("/dev/null", O_RDWR);
    int fd;
    if (null < 0) return;
    for (fd = 0; fd < KEPT_FDS; fd++) {
        struct stat file;
        if (kept->places[fd] >= 0 && fstat(fd, &file) == 0 && file.st_dev == output.st_dev && file.st_ino == output.st_ino) {
            const int flags = fcntl(fd, F_GETFD);
            dup2(null, fd);
            fcntl(fd, F_SETFD, flags);
        }
    }
    close(null);
}

/* Returns TRUE in the child */
static bool try_mutation(pTHX_ point_t *point, int choice) {
    const Size_t index = point - points;
    kept_t kept;
    pid_t child;
    dSAVE_ERRNO;

    point->choices[choice].done = TRUE;
    child = start_child(aTHX_ &kept);
    if (child == 0) {
        verdict_end = kept.ends[1];
        put_back(&kept, TRUE);
        silence(&kept);
        RESTORE_ERRNO;
        become_mutant(aTHX_ point, point->choices[choice].what);
        RESTORE_ERRNO;
        return TRUE;
    }
    if (child > 0) {
        const char *status = result_of(child, kept.ends[0]);
        if (!stopped_by) {
            const IV number = point->choices[choice].number;
            report("status\t%d.%" UVuf "\t%d\t%s\n", (int)point->owner, (UV)index, choice, status);
            if (marks && number >= 0 && strNE(status, "survived")) ((volatile char *)marks)[(2 * own_row + 1) * mark_count + number] = 1;
        }
        put_back(&kept, FALSE);
    }
    RESTORE_ERRNO;
    return FALSE;
}

/* Waits for the recorder. A signal that arrives meanwhile may be one that it waits for. Returns the seconds of
 * the CPU that it has used, or less than 0 when it has failed. */
static NV seconds_of(pTHX_ pid_t child, int pipe_end, NV *elapsed) {
    struct pollfd wanted;
    struct timeval start;
    struct rusage used;
    int status = 0;
    wanted.fd = pipe_end; wanted.events = POLLIN; wanted.revents = 0;
    gettimeofday(&start, NULL);
    while (wait4(child, &status, WNOHANG, &used) != child) {
        if (stopped_by || PL_sig_pending || elapsed_since(&start) >= recorder_limit) { end_all(child); return -1; }
        if (wanted.revents) poll(NULL, 0, 1); /* closed: it is about to end */
        else poll(&wanted, 1, 50);
    }
    kill(-child, SIGKILL); /* what it has started, and did not wait for */
    if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) return -1;
    *elapsed = elapsed_since(&start) / 1000.0;
    return used.ru_utime.tv_sec + used.ru_stime.tv_sec + (used.ru_utime.tv_usec + used.ru_stime.tv_usec) / 1e6;
}

/* So that perl starts only once for a test. Before the first mutant, a child goes on without mutations, up to the
 * end, and records. The parent waits, and knows then what to expect from the mutants. Returns TRUE where the
 * recording goes on. */
static bool split(pTHX) {
    kept_t kept;
    pid_t child;
    NV seconds, elapsed = 0;
    dSAVE_ERRNO;

    can_split = FALSE;
    child = start_child(aTHX_ &kept);
    if (child < 0) return TRUE;
    if (child == 0) {
        put_back(&kept, TRUE);
        parent = this_process();
        hide_process(aTHX);
        call_worker(aTHX_ "Test2::Mutation::Worker::_in_recorder", 0, 0);
        RESTORE_ERRNO;
        return TRUE;
    }
    seconds = seconds_of(aTHX_ child, kept.ends[0], &elapsed);
    put_back(&kept, FALSE);
    is_recording = FALSE;
    if (!call_worker(aTHX_ "Test2::Mutation::Worker::_is_worth_it", seconds, elapsed)) {
        is_stopping = TRUE;
        PL_exit_flags |= PERL_EXIT_EXPECTED;
        my_exit(0);
    }
    RESTORE_ERRNO;
    return FALSE;
}

static void report_blocked(point_t *point, int choice) {
    if (!point->choices[choice].blocked) report("blocked\t%d.%" UVuf "\t%d\n", (int)point->owner, (UV)(point - points), choice);
    point->choices[choice].blocked = TRUE;
}

/* Returns whether the first mutant can start here */
static bool record(pTHX_ point_t *point) {
    int choice;
    bool is_due = FALSE;
    if (point->visits == UNKNOWN) { point->visits = 0; point->last_subtest = 0; }
    point->visits++;
    if (!is_in_subtest) point->last_subtest = UNKNOWN;
    else if (point->last_subtest != UNKNOWN) point->last_subtest = subtest;
    for (choice = 0; choice < point->count; choice++) {
        if (point->choices[choice].done || (point->choices[choice].matters && !can_split)) continue;
        if (!differs(aTHX_ point, point->choices[choice].what)) continue;
        point->choices[choice].matters = TRUE;
        if (!can_split) continue;
        if (has_children()) report_blocked(point, choice);
        else is_due = TRUE;
    }
    return is_due;
}

/* Returns whether this process is the one to try it */
static bool take(point_t *point, int choice) {
    const IV number = point->choices[choice].number;
    Size_t row;
    bool is_free = TRUE;
    /* Once more when the test loads the file again, whatever has happened to the first one */
    if (!marks || number < 0 || is_own[number]) return TRUE;
    for (row = 0; is_free && row < mark_rows; row++) is_free = !((volatile char *)marks)[(2 * row + 1) * mark_count + number];
    if (is_free && __sync_bool_compare_and_swap(&marks[2 * own_row * mark_count + number], 0, 1)) {
        is_own[number] = TRUE;
        return TRUE;
    }
    point->choices[choice].done = TRUE;
    report("left\t%d.%" UVuf "\t%d\n", (int)point->owner, (UV)(point - points), choice);
    return FALSE;
}

/* Tries the mutants that make a difference here. Returns whether this process is one of them now. */
static bool try_choices(pTHX_ OP *op, point_t *point) {
    int choice, left = 0;
    for (choice = 0; choice < point->count; choice++) {
        if (is_stopping || point->choices[choice].done) continue;
        if (!differs(aTHX_ point, point->choices[choice].what)) left++;
        else if (has_children()) {
            report_blocked(point, choice);
            left++;
        }
        else if (take(point, choice) && try_mutation(aTHX_ point, choice)) return TRUE;
    }
    if (!left) op->op_ppaddr = PL_ppaddr[point->type];
    return FALSE;
}

static void report_reached(point_t *point) {
    if (!point->reached) report("reached\t%d.%" UVuf "\n", (int)point->owner, (UV)(point - points));
    point->reached = TRUE;
}

static OP *pp_point(pTHX) {
    OP *op = PL_op;
    const UV index = *slot_of(op);
    point_t *point;
    if (!index) croak("Test2::Mutation: an op without a point");
    point = &points[index - 1];

    /* In a mutant, and in a process that the test itself has started. What fails there is seen elsewhere. */
    if (this_process() != parent) {
        if (!is_mutant && point->count) report("elsewhere\t%d.%" UVuf "\n", (int)point->owner, (UV)(index - 1));
        op->op_ppaddr = PL_ppaddr[point->type];
    }
    /* Nothing to change here. As long as the file is compiled, the choices are not known, and the op stays as it is. */
    else if (!point->count) {
        if (!collecting) op->op_ppaddr = PL_ppaddr[point->type];
    }
    else if (!is_stopping) {
        report_reached(point);
        if (is_recording && (!record(aTHX_ point) || split(aTHX))) return PL_ppaddr[point->type](aTHX);
        if (try_choices(aTHX_ op, point)) return op->op_ppaddr(aTHX);
    }
    return PL_ppaddr[point->type](aTHX);
}

MODULE = Test2::Mutation::Worker  PACKAGE = Test2::Mutation::Worker

PROTOTYPES: DISABLE
VERSIONCHECK: DISABLE

void
_setup(const char *path, bool is_first, IV limit)
  CODE:
    is_recording = is_first;
    can_split = limit > 0; recorder_limit = limit;
    report_path = savepv(path);
    if (fstat(1, &output) != 0) croak("STDOUT: %s", strerror(errno));
    remember_process();
    parent = original = this_process();
    previous_peep = PL_peepp; PL_peepp = on_peep;

void
_set_limits(IV cpu, IV wall)
  CODE:
    cpu_limit = cpu; wall_limit = wall;

void
_share(const char *path, UV count, UV rows, UV row)
  CODE:
    const int fd = open(path, O_RDWR);
    void *shared = fd < 0 ? MAP_FAILED : mmap(NULL, 2 * rows * count, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (shared == MAP_FAILED) croak("%s: %s", path, strerror(errno));
    close(fd);
    marks = (char *)shared; mark_count = count; mark_rows = rows; own_row = row;
    Newxz(is_own, count, bool);

void
_number(UV index, int choice, IV number)
  CODE:
    points[index].choices[choice].number = number;

UV
_collect()
  CODE:
    collecting = TRUE;
    RETVAL = point_count;
  OUTPUT:
    RETVAL

void
_collected(UV from)
  PPCODE:
    /* The addresses of the points since then */
    collecting = FALSE;
    EXTEND(SP, (SSize_t)(point_count - from));
    for (; from < point_count; from++) mPUSHu(PTR2UV(points[from].op));

void
_aim(UV index, ...)
  CODE:
    /* What the mutations of a point do: the name of an op, "negate" or "never" */
    point_t *point = &points[index];
    int i;
    if (items - 1 > MAX_CHOICES) croak("Too many mutations");
    for (i = 0; i < items - 1; i++) {
        const char *name = SvPV_nolen(ST(i + 1));
        int what = NEGATE;
        /* An empty one was noticed by an earlier test */
        point->choices[i].done = !*name;
        if (strEQ(name, "never")) what = NEVER;
        else if (*name && strNE(name, "negate")) {
            for (what = 0; what < MAXO && strNE(PL_op_name[what], name); what++) ;
            if (what == MAXO) croak("No op is called %s", name);
        }
        point->choices[i].what = what;
        point->choices[i].number = -1;
    }
    point->count = items - 1;
    /* A process that has started meanwhile reports the points as its own */
    point->owner = this_process();

void
_expect(UV index, IV visits, int last)
  CODE:
    /* What the run without mutations has seen */
    points[index].visits = visits; points[index].last_subtest = last;

void
_record()
  CODE:
    Size_t i;
    int choice;
    FILE *out = fopen(report_path, "a");
    if (!out) croak("%s: %s", report_path, strerror(errno));
    for (i = 0; i < point_count; i++) {
        const point_t *point = &points[i];
        if (!point->count || !point->reached) continue;
        fprintf(out, "seen\t%d.%" UVuf "\t%" IVdf "\t%d", (int)point->owner, (UV)i, point->visits, point->last_subtest);
        for (choice = 0; choice < point->count; choice++) fprintf(out, "\t%d", point->choices[choice].matters);
        fprintf(out, "\n");
    }
    fprintf(out, "end\n");
    fclose(out);

void
_enter_subtest()
  CODE:
    subtest++;
    is_in_subtest = TRUE;

void
_leave_subtest()
  CODE:
    is_in_subtest = FALSE;

bool
_is_over()
  CODE:
    /* Whether a mutant is after the last subtest that it can change */
    RETVAL = is_mutant && last_subtest != UNKNOWN && !is_in_subtest && subtest >= last_subtest;
  OUTPUT:
    RETVAL

bool
_is_recording()
  CODE:
    RETVAL = is_recording;
  OUTPUT:
    RETVAL

bool
_is_parent()
  CODE:
    RETVAL = this_process() == parent;
  OUTPUT:
    RETVAL

void
_end(bool has_passed)
  CODE:
    /* Without the destructors that are left: what they remove is still used by the parent */
    tell(has_passed ? SURVIVED : FAILED);
    _exit(has_passed ? 0 : 1);
