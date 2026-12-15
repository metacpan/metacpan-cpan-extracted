#include "shm_api.c"
#include <stdarg.h>
#include <sys/wait.h>
#include <time.h>

#define CHECK(expr) do { if (!(expr)) { \
    fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #expr); exit(1); \
} } while (0)

static ShmValue int_value(int64_t value) {
    ShmValue result = { .integer = value };
    return result;
}

static size_t registry_count(void) {
    size_t count = 0;
    for (size_t i = 0; i < SHM_WRLOCK_BUCKETS; i++)
        for (ShmWrlockMap *entry = shm_wrlock_maps[i]; entry; entry = entry->next) count++;
    return count;
}

static void check_route_detach(const char *dir) {
    char path[PATH_MAX];
    int n = snprintf(path, sizeof(path), "%s/set-0", dir);
    CHECK(n > 0 && (size_t)n < sizeof(path));
    ShmTable *table;
    CHECK(shm_attach_sharded(path, SHM_II, NULL, &table) == SHM_OK);
    ShmMapping *map, *borrowed;
    alarm(15);
    CHECK(pthread_mutex_lock(&shm_attach_mu) == 0);
    CHECK(shm_route_borrowed(table, int_value(42), &borrowed) == SHM_OK);
    CHECK(__atomic_load_n(&borrowed->refs, __ATOMIC_RELAXED) == 1);
    CHECK(shm_route(table, int_value(42), &map) == SHM_OK);
    CHECK(map == borrowed);
    CHECK(__atomic_load_n(&map->refs, __ATOMIC_RELAXED) == 2);
    shm_detach(map);
    CHECK(__atomic_load_n(&map->refs, __ATOMIC_RELAXED) == 1);
    CHECK(pthread_mutex_unlock(&shm_attach_mu) == 0);
    alarm(0);
    shm_table_free(table);
    CHECK(!shm_attached && registry_count() == 0);
}

static void check_attach_frozen(const char *path) {
    ShmMapping *rw, *ro, *second;
    ShmAttachOptions readonly = { .flags = SHM_ATTACH_READONLY };
    CHECK(shm_attach(path, SHM_II, NULL, &rw) == SHM_OK);
    CHECK(shm_attach(path, SHM_II, &readonly, &ro) == SHM_INCOMPATIBLE && !ro);
    ShmCtx *ctx = shm_ctx_new(0);
    ShmHandle *h;
    ShmValue key = int_value(1);
    CHECK(ctx && start_op(ctx, rw, key, SHM_OP_WRITE, NULL, &h) == SHM_OK);
    shm_seal(h);
    shm_detach(rw); /* The lane still pins the original mapping. */
    CHECK(shm_attach(path, SHM_II, &readonly, &ro) == SHM_OK);
    CHECK(ro != rw && ro->readonly);
    CHECK(shm_attach(path, SHM_II, &readonly, &second) == SHM_OK && second == ro);
    shm_detach(second);
    CHECK(shm_attach(path, SHM_II, NULL, &second) == SHM_READONLY && !second);
    int64_t value;
    CHECK(shm_get_copy(ctx, ro, key, &value, sizeof(value), NULL, NULL) == SHM_OK && value == 17);
    CHECK(shm_put_ttl(ctx, ro, key, int_value(18), 0) == SHM_READONLY);
    shm_ctx_free(ctx);
    CHECK(shm_attach(path, SHM_II, NULL, &second) == SHM_READONLY && !second);
    shm_detach(ro);
    CHECK(!shm_attached && registry_count() == 0);
}

static void set_write(const char *path, uint32_t seq, uint32_t wlock) {
    int fd = open(path, O_RDWR | O_CLOEXEC);
    CHECK(fd >= 0);
    CHECK(pwrite(fd, &seq, sizeof(seq), offsetof(ShmHeader, seq)) == sizeof(seq));
    CHECK(pwrite(fd, &wlock, sizeof(wlock), offsetof(ShmHeader, wlock)) == sizeof(wlock));
    close(fd);
}

#ifdef __linux__
struct orphan { const char *path; uint32_t seq; int ready, release; };

static void *orphan_writer(void *arg) {
    struct orphan *o = arg;
    set_write(o->path, o->seq, SHM_RWLOCK_WR(getpid()));
    char byte;
    if (write(o->ready, "", 1) != 1 || read(o->release, &byte, 1) != 1) _exit(1);
    set_write(o->path, o->seq + 1, 0);
    _exit(0);
}

static pid_t reap_at_stat, reaping_at_stat;

static int is_stat_of(const char *path, pid_t pid) {
    char stat_path[32];
    snprintf(stat_path, sizeof(stat_path), "/proc/%d/stat", (int)pid);
    return pid && !strcmp(path, stat_path);
}

/* Opening /proc/<reap_at_stat>/stat reaps that zombie first and then fails, as
 * when its parent reaps it between a liveness check's kill(0) and its read.
 * /proc/<reaping_at_stat>/stat reads as the kernel shows a zombie being reaped. */
int open(const char *path, int flags, ...) {
    mode_t mode = 0;
    if (flags & O_CREAT) {
        va_list ap;
        va_start(ap, flags);
        mode = (mode_t)va_arg(ap, int);
        va_end(ap);
    }
    if (is_stat_of(path, reap_at_stat)) {
        int wstatus;
        waitpid(reap_at_stat, &wstatus, 0);
        reap_at_stat = 0;
        errno = ENOENT;
        return -1;
    }
    if (is_stat_of(path, reaping_at_stat)) {
        int fds[2];
        if (pipe(fds)) return -1;
        dprintf(fds[1], "%d (probe) X 1 1 1 0 -1 4194560 0 0 0 0 0 0 0 0 20 0 1 0 1\n",
                (int)reaping_at_stat);
        close(fds[1]);
        reaping_at_stat = 0;
        return fds[0];
    }
    return (int)syscall(SYS_openat, AT_FDCWD, path, flags, mode);
}

static int leader_gone(pid_t pid) {
    char path[64], buf[4096];
    snprintf(path, sizeof(path), "/proc/%d/status", (int)pid);
    for (int i = 0; i < 1000; i++) {
        int fd = open(path, O_RDONLY | O_CLOEXEC);
        ssize_t n = fd < 0 ? -1 : read(fd, buf, sizeof(buf) - 1);
        if (fd >= 0) close(fd);
        if (n > 0) {
            buf[n] = '\0';
            const char *state = strstr(buf, "\nState:\t");
            if (state && state[8] == 'Z') return 1;
        }
        usleep(10000);
    }
    return 0;
}

static pid_t zombie_child(void) {
    pid_t child = fork();
    CHECK(child >= 0);
    if (!child) _exit(0);
    CHECK(leader_gone(child));
    return child;
}

/* A holder reaped, or being reaped, while its liveness is checked is dead. */
static void check_reaped_holder(const char *path) {
    alarm(15);
    pid_t child = zombie_child();
    reap_at_stat = child;
    CHECK(!shm_pid_alive((uint32_t)child));
    CHECK(!reap_at_stat);

    ShmMapping *m;
    CHECK(shm_attach(path, SHM_II, NULL, &m) == SHM_OK);
    child = zombie_child();
    __atomic_store_n(&m->hdr->wlock, SHM_RWLOCK_WR((uint32_t)child), __ATOMIC_SEQ_CST);
    reap_at_stat = child;
    ShmWriterState state = SHM_WRITER_LIVE;
    CHECK(shm_writer_state(m, &state) == SHM_OK);
    CHECK(!reap_at_stat);
    CHECK(state == SHM_WRITER_DEAD);
    __atomic_store_n(&m->hdr->wlock, 0, __ATOMIC_SEQ_CST);

    child = zombie_child();
    reaping_at_stat = child;
    CHECK(!shm_pid_alive((uint32_t)child));
    CHECK(!reaping_at_stat);
    int wstatus;
    CHECK(waitpid(child, &wstatus, 0) == child);

    child = zombie_child();
    CHECK(!shm_pid_alive((uint32_t)child));
    CHECK(waitpid(child, &wstatus, 0) == child);
    CHECK(shm_pid_alive((uint32_t)getpid()));
    shm_detach(m);
}

/* A leader that called pthread_exit is a zombie while its other threads run. */
static void check_orphan_writer(const char *path, ShmMapping *m, ShmCtx *quick, uint32_t seq) {
    int ready[2], release[2];
    CHECK(pipe(ready) == 0 && pipe(release) == 0);
    pid_t child = fork();
    CHECK(child >= 0);
    if (!child) {
        static struct orphan o;
        pthread_t t;
        close(release[1]);
        o.path = path; o.seq = seq; o.ready = ready[1]; o.release = release[0];
        if (pthread_create(&t, NULL, orphan_writer, &o)) _exit(1);
        pthread_exit(NULL);
    }
    char byte;
    close(ready[1]);
    close(release[0]);
    CHECK(read(ready[0], &byte, 1) == 1);
    CHECK(leader_gone(child));
    CHECK(shm_exists(quick, m, int_value(1)) == SHM_TIMEOUT);
    CHECK(write(release[1], "", 1) == 1);
    int wstatus;
    CHECK(waitpid(child, &wstatus, 0) == child && WIFEXITED(wstatus) && !WEXITSTATUS(wstatus));
    close(ready[0]);
    close(release[1]);
}
#endif

static void check_odd_frozen(const char *path) {
    ShmMapping *m;
    ShmAttachOptions readonly = { .flags = SHM_ATTACH_READONLY };
    CHECK(shm_attach(path, SHM_II, &readonly, &m) == SHM_OK);
    ShmCtx *ctx = shm_ctx_new(0), *quick = shm_ctx_new(50);
    ShmValue key = int_value(1);
    int64_t value = -1;
    size_t len = 99;
    CHECK(ctx && quick);
    uint32_t seq = m->hdr->seq;
    CHECK(!(seq & 1));
    set_write(path, seq + 1, 0);
    CHECK(shm_get_copy(ctx, m, key, &value, sizeof(value), &len, NULL) == SHM_CORRUPT);
    CHECK(value == -1 && len == 0);
    CHECK(shm_exists(ctx, m, key) == SHM_CORRUPT);
    ShmCtx *instant = shm_ctx_new(1);
    CHECK(instant && shm_exists(instant, m, key) == SHM_CORRUPT);
    shm_ctx_free(instant);
    ShmMapping *again;
    CHECK(shm_attach(path, SHM_II, &readonly, &again) == SHM_CORRUPT && !again);
    set_write(path, seq + 1, SHM_RWLOCK_WR(getppid()));
    CHECK(shm_exists(quick, m, key) == SHM_TIMEOUT);
    CHECK(shm_attach(path, SHM_II, &readonly, &again) == SHM_AGAIN && !again);
    set_write(path, seq + 2, 0);
    CHECK(shm_get_copy(ctx, m, key, &value, sizeof(value), &len, NULL) == SHM_OK);
    CHECK(value == 55 && len == sizeof(value));

    int ready[2];
    CHECK(pipe(ready) == 0);
    pid_t writer = fork();
    CHECK(writer >= 0);
    if (!writer) {
        set_write(path, seq + 3, SHM_RWLOCK_WR(getpid()));
        if (write(ready[1], "", 1) != 1) _exit(1);
        usleep(300000);
        set_write(path, seq + 4, 0);
        _exit(0);
    }
    char byte;
    close(ready[1]);
    CHECK(read(ready[0], &byte, 1) == 1);
    ShmCtx *patient = shm_ctx_new(10000);
    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    CHECK(patient && shm_get_copy(patient, m, key, &value, sizeof(value), &len, NULL) == SHM_OK);
    clock_gettime(CLOCK_MONOTONIC, &t1);
    CHECK(value == 55 && t1.tv_sec - t0.tv_sec < 5);
    int wstatus;
    CHECK(waitpid(writer, &wstatus, 0) == writer && WIFEXITED(wstatus) && !WEXITSTATUS(wstatus));
    close(ready[0]);
    shm_ctx_free(patient);
#ifdef __linux__
    check_orphan_writer(path, m, quick, seq + 5);
    CHECK(shm_get_copy(ctx, m, key, &value, sizeof(value), &len, NULL) == SHM_OK && value == 55);
#endif
    shm_ctx_free(quick);
    shm_ctx_free(ctx);
    shm_detach(m);
}

static const char *const status_names[] = { "ok", "miss", "too-large", "incompatible", "corrupt",
    "timeout", "again", "invalid", "nomem", "io", "readonly", "exists", "stale" };

static void expect_status(const char *what, ShmStatus status, const char *expected) {
    CHECK((size_t)status < sizeof(status_names) / sizeof(status_names[0]));
    if (strcmp(status_names[status], expected)) {
        fprintf(stderr, "%s: %s, expected %s\n", what, status_names[status], expected);
        exit(1);
    }
}

static void check_sharded_status(const char *prefix, const char *expected) {
    ShmTable *table;
    ShmStatus status = shm_attach_sharded(prefix, SHM_II, NULL, &table);
    expect_status(prefix, status, expected);
    if (status == SHM_OK) shm_table_free(table);
}

static void check_attach_status(const char *path, const char *expected) {
    ShmMapping *m;
    ShmAttachOptions readonly = { .flags = SHM_ATTACH_READONLY };
    ShmStatus status = shm_attach(path, SHM_II, &readonly, &m);
    expect_status(path, status, expected);
    if (status == SHM_OK) shm_detach(m);
}

static void check_invalid_mutators(const char *path) {
    ShmMapping *m;
    CHECK(shm_attach(path, SHM_SS, NULL, &m) == SHM_OK);
    ShmCtx *ctx = shm_ctx_new(0);
    ShmValue key = { .bytes = "hot", .size = 3 };
    ShmValue oversized = { .size = (size_t)SHM_MAX_STR_LEN + 1 };
    ShmValue invalid = { .size = 1 };
    int64_t value = -1;
    CHECK(ctx);
    CHECK(shm_put_ttl(ctx, m, key, oversized, 0) == SHM_TOO_LARGE);
    CHECK(ctx->count == 0 && m->refs == 1);
    CHECK(shm_put_ttl(ctx, m, key, invalid, 0) == SHM_INVALID);
    CHECK(ctx->count == 0 && m->refs == 1);
    CHECK(shm_incr_by(ctx, m, key, 1, &value) == SHM_INCOMPATIBLE && value == -1);
    CHECK(ctx->count == 0 && m->refs == 1);
    CHECK(shm_cas_i64(ctx, m, key, 0, 1) == SHM_INCOMPATIBLE);
    CHECK(ctx->count == 0 && m->refs == 1);
    ShmValue same = { .bytes = "hot_value", .size = 9 };
    CHECK(shm_put_ttl(ctx, m, key, same, 5) == SHM_INCOMPATIBLE);
    CHECK(ctx->count == 0 && m->refs == 1);
    CHECK(shm_exists(ctx, m, key) == SHM_OK);
    CHECK(ctx->count == 1 && m->refs == 2);
    CHECK(shm_put_ttl(ctx, m, key, same, 0) == SHM_OK);
    CHECK(shm_put_ttl(ctx, m, key, same, SHM_API_DEFAULT_TTL) == SHM_OK);
    shm_ctx_free(ctx);
    shm_detach(m);
}

struct AttachRace {
    const char *path;
    pthread_barrier_t barrier;
    ShmMapping *shared;
};

static void *attach_worker(void *arg) {
    struct AttachRace *race = arg;
    pthread_barrier_wait(&race->barrier);
    ShmMapping *m, *expected = NULL;
    CHECK(shm_attach(race->path, SHM_II, NULL, &m) == SHM_OK);
    if (!__atomic_compare_exchange_n(&race->shared, &expected, m, 0,
            __ATOMIC_RELAXED, __ATOMIC_RELAXED))
        CHECK(m == expected);
    pthread_barrier_wait(&race->barrier);
    shm_detach(m);
    return NULL;
}

static void check_attach_race(const char *path) {
    enum { ATTACHERS = 16 };
    pthread_t workers[ATTACHERS];
    struct AttachRace race = { .path = path };
    CHECK(pthread_barrier_init(&race.barrier, NULL, ATTACHERS) == 0);
    for (size_t i = 0; i < ATTACHERS; i++)
        CHECK(pthread_create(&workers[i], NULL, attach_worker, &race) == 0);
    for (size_t i = 0; i < ATTACHERS; i++)
        CHECK(pthread_join(workers[i], NULL) == 0);
    CHECK(pthread_barrier_destroy(&race.barrier) == 0);
    CHECK(!shm_attached && registry_count() == 0);
}

static void check_registry(const char *dir) {
    enum { MAPS = 320 };
    ShmMapping *maps[MAPS];
    ShmCtx *ctx = shm_ctx_new(0), *other = shm_ctx_new(0);
    CHECK(ctx && other);
    ShmValue one = int_value(1);
    for (size_t i = 0; i < MAPS; i++) {
        char path[PATH_MAX];
        int n = snprintf(path, sizeof(path), "%s/many-%zu", dir, i);
        CHECK(n > 0 && (size_t)n < sizeof(path));
        CHECK(shm_attach(path, SHM_II, NULL, &maps[i]) == SHM_OK);
        CHECK(shm_put_ttl(ctx, maps[i], one, int_value(i), 0) == SHM_OK);
    }
    CHECK(registry_count() == MAPS);
    CHECK(shm_writer_registry_overflows() == 0);

    ShmMapping *last = maps[MAPS - 1];
    __atomic_store_n(&last->hdr->wlock, SHM_RWLOCK_WR((uint32_t)getpid()), __ATOMIC_SEQ_CST);
    CHECK(shm_put_ttl(ctx, last, one, int_value(700), 0) == SHM_OK);
    CHECK(last->hdr->stat_recoveries == 1);

    CHECK(shm_exists(other, last, one) == SHM_OK);
    ShmHandle *holding;
    CHECK(start_op(ctx, last, one, SHM_OP_WRITE, NULL, &holding) == SHM_OK);
    CHECK(shm_rwlock_wrlock(holding));
    CHECK(shm_ctx_release_all(other) == SHM_OK);
    CHECK(shm_ctx_release_all(ctx) == SHM_AGAIN);
    CHECK(shm_exists(ctx, last, one) == SHM_AGAIN);
    shm_rwlock_wrunlock(holding);
    shm_ctx_free(other);

    for (size_t i = 0; i < MAPS; i++) shm_detach(maps[i]);
    CHECK(registry_count() == MAPS); /* the lane's bindings still pin them */
    CHECK(shm_ctx_release_all(ctx) == SHM_OK);
    CHECK(registry_count() == 0);
    shm_ctx_free(ctx);
}

static ShmValue str_value(const char *s) {
    ShmValue result = { .bytes = s, .size = strlen(s) };
    return result;
}

static ShmMapping *attach_in(const char *dir, const char *name, ShmVariant variant) {
    char path[PATH_MAX];
    int n = snprintf(path, sizeof(path), "%s/%s", dir, name);
    CHECK(n > 0 && (size_t)n < sizeof(path));
    ShmMapping *m;
    CHECK(shm_attach(path, variant, NULL, &m) == SHM_OK);
    return m;
}

static void expect_add(ShmCtx *ctx, ShmMapping *m, ShmValue key, ShmValue value, uint32_t ttl,
                       const char *expected) {
    expect_status("shm_add_ttl", shm_add_ttl(ctx, m, key, value, ttl), expected);
}

static void check_add(const char *dir) {
    ShmCtx *ctx = shm_ctx_new(0);
    CHECK(ctx);
    static const struct { const char *name; ShmVariant variant; } maps[] = {
        { "add-II", SHM_II }, { "add-IS", SHM_IS }, { "add-SI", SHM_SI }, { "add-SS", SHM_SS } };
    for (size_t i = 0; i < sizeof(maps) / sizeof(maps[0]); i++) {
        ShmMapping *m = attach_in(dir, maps[i].name, maps[i].variant);
        int skey = maps[i].variant == SHM_SI || maps[i].variant == SHM_SS;
        int sval = maps[i].variant == SHM_IS || maps[i].variant == SHM_SS;
        ShmValue key = skey ? str_value("key") : int_value(1);
        ShmValue first = sval ? str_value("first") : int_value(10);
        ShmValue second = sval ? str_value("second") : int_value(11);
        expect_add(ctx, m, key, first, 0, "ok");
        expect_add(ctx, m, key, second, 0, "exists");
        expect_add(ctx, m, key, second, SHM_API_DEFAULT_TTL, "exists");
        char out[16];
        size_t len;
        CHECK(shm_get_copy(ctx, m, key, out, sizeof(out), &len, NULL) == SHM_OK);
        if (sval) CHECK(len == 5 && !memcmp(out, "first", 5));
        else CHECK(len == 8 && !memcmp(out, &first.integer, 8));
        ShmValue other = skey ? str_value("other") : int_value(2);
        expect_add(ctx, m, other, second, 5, "incompatible");
        CHECK(shm_exists(ctx, m, other) == SHM_MISS);
        expect_add(ctx, m, other, second, SHM_API_DEFAULT_TTL, "ok");
        shm_detach(m);
    }

    ShmMapping *ttl = attach_in(dir, "add-ttl", SHM_SS);
    expect_add(ctx, ttl, str_value("stale"), str_value("fresh"), SHM_API_DEFAULT_TTL, "ok");
    expect_add(ctx, ttl, str_value("live"), str_value("taken"), 7, "exists");
    expect_add(ctx, ttl, str_value("perm"), str_value("p"), 0, "ok");
    expect_add(ctx, ttl, str_value("short"), str_value("s"), 7, "ok");
    expect_add(ctx, ttl, str_value("short"), str_value("t"), 7, "exists");
    shm_detach(ttl);

    ShmMapping *full = attach_in(dir, "add-full", SHM_II);
    int64_t n = 0;
    while (shm_put_ttl(ctx, full, int_value(n), int_value(n), 0) == SHM_OK) CHECK(++n < 1000);
    CHECK(n >= 16);
    expect_add(ctx, full, int_value(n), int_value(n), 0, "too-large");
    expect_add(ctx, full, int_value(0), int_value(n), 0, "exists");
    CHECK(shm_exists(ctx, full, int_value(n)) == SHM_MISS);
    shm_detach(full);

    /* A leaked key per failed add would fill this 4 KiB arena. */
    ShmMapping *arena = attach_in(dir, "add-arena", SHM_SS);
    static char big[8000];
    ShmValue huge = { .bytes = big, .size = sizeof(big) };
    ShmValue long_key = str_value("a-key-long-enough-for-the-arena");
    for (int i = 0; i < 500; i++) expect_add(ctx, arena, long_key, huge, 0, "too-large");
    CHECK(shm_exists(ctx, arena, long_key) == SHM_MISS);
    expect_add(ctx, arena, long_key, str_value("fits"), 0, "ok");
    shm_detach(arena);

    char frozen[PATH_MAX];
    int len = snprintf(frozen, sizeof(frozen), "%s/frozen", dir);
    CHECK(len > 0 && (size_t)len < sizeof(frozen));
    ShmAttachOptions readonly = { .flags = SHM_ATTACH_READONLY };
    ShmMapping *ro;
    CHECK(shm_attach(frozen, SHM_II, &readonly, &ro) == SHM_OK);
    expect_add(ctx, ro, int_value(9), int_value(9), 0, "readonly");
    shm_detach(ro);
    shm_ctx_free(ctx);
}

#define RACE_ROUNDS 20000
#define RACE_THREADS 4

struct AddRace {
    ShmTable *table;
    const char *tag;
    int thread;
    pthread_barrier_t *barrier;
    char won[RACE_ROUNDS][32];
};

static void *add_racer(void *arg) {
    struct AddRace *r = arg;
    ShmCtx *ctx = shm_ctx_new(0);
    CHECK(ctx);
    pthread_barrier_wait(r->barrier);
    for (int i = 0; i < RACE_ROUNDS; i++) {
        char key[32], value[32];
        snprintf(key, sizeof(key), "race-%d", i);
        snprintf(value, sizeof(value), "%s-t%d", r->tag, r->thread);
        ShmMapping *m;
        CHECK(shm_route_borrowed(r->table, str_value(key), &m) == SHM_OK);
        ShmStatus status = shm_add_ttl(ctx, m, str_value(key), str_value(value), SHM_API_DEFAULT_TTL);
        CHECK(status == SHM_OK || status == SHM_EXISTS);
        if (status == SHM_OK) memcpy(r->won[i], value, sizeof(value));
    }
    shm_ctx_free(ctx);
    return NULL;
}

/* Attach, report ready, wait for stdin to close, then race; print each won round. */
static void check_add_race(const char *prefix, const char *tag) {
    ShmTable *table;
    CHECK(shm_attach_sharded(prefix, SHM_SS, NULL, &table) == SHM_OK);
    puts("ready");
    CHECK(fflush(stdout) == 0);
    while (getchar() != EOF) {}
    pthread_barrier_t barrier;
    CHECK(pthread_barrier_init(&barrier, NULL, RACE_THREADS) == 0);
    static struct AddRace racers[RACE_THREADS];
    pthread_t threads[RACE_THREADS];
    for (int t = 0; t < RACE_THREADS; t++) {
        racers[t] = (struct AddRace){ .table = table, .tag = tag, .thread = t, .barrier = &barrier };
        CHECK(pthread_create(&threads[t], NULL, add_racer, &racers[t]) == 0);
    }
    for (int t = 0; t < RACE_THREADS; t++) CHECK(pthread_join(threads[t], NULL) == 0);
    for (int t = 0; t < RACE_THREADS; t++)
        for (int i = 0; i < RACE_ROUNDS; i++)
            if (racers[t].won[i][0]) printf("%d %s\n", i, racers[t].won[i]);
    CHECK(fflush(stdout) == 0);
    pthread_barrier_destroy(&barrier);
    shm_table_free(table);
}

static const ShmAttachOptions observe = { .flags = SHM_ATTACH_OBSERVE };

static ShmMapping *observe_in(const char *dir, const char *name, ShmVariant variant) {
    char path[PATH_MAX];
    int n = snprintf(path, sizeof(path), "%s/%s", dir, name);
    CHECK(n > 0 && (size_t)n < sizeof(path));
    ShmMapping *m;
    CHECK(shm_attach(path, variant, &observe, &m) == SHM_OK);
    CHECK(m->readonly && m->observe);
    return m;
}

static void expect_ss(ShmCtx *ctx, ShmMapping *m, const char *key, const char *value) {
    char out[64];
    size_t len;
    expect_status(key, shm_get_copy(ctx, m, str_value(key), out, sizeof(out), &len, NULL),
                  value ? "ok" : "miss");
    if (value) CHECK(len == strlen(value) && !memcmp(out, value, len));
}

static void check_observe(const char *dir) {
    CHECK(shm_api_version() == 6);
    char path[PATH_MAX];
    int n = snprintf(path, sizeof(path), "%s/obs-lru", dir);
    CHECK(n > 0 && (size_t)n < sizeof(path));
    ShmAttachOptions both = { .flags = SHM_ATTACH_OBSERVE | SHM_ATTACH_READONLY };
    ShmMapping *m;
    CHECK(shm_attach(path, SHM_SS, &both, &m) == SHM_INVALID && !m);

    ShmCtx *ctx = shm_ctx_new(200);
    CHECK(ctx);
    m = observe_in(dir, "obs-lru", SHM_SS);
    expect_ss(ctx, m, "a", "alpha");
    expect_ss(ctx, m, "b", "beta");
    expect_ss(ctx, m, "gone", NULL);
    expect_ss(ctx, m, "none", NULL);
    CHECK(shm_exists(ctx, m, str_value("a")) == SHM_OK);
    char tiny[2];
    size_t len = 0;
    CHECK(shm_get_copy(ctx, m, str_value("a"), tiny, sizeof(tiny), &len, NULL) == SHM_TOO_LARGE && len == 5);
    expect_status("put", shm_put_ttl(ctx, m, str_value("a"), str_value("x"), 0), "readonly");
    expect_status("add", shm_add_ttl(ctx, m, str_value("c"), str_value("x"), 0), "readonly");
    expect_status("delete", shm_delete(ctx, m, str_value("a")), "readonly");
    CHECK(shm_ctx_slots_in_use(ctx) == 0);
    CHECK(shm_ctx_release_all(ctx) == SHM_OK);
    shm_detach(m);

    /* The observer follows growth and sees a same-process writer as live. */
    ShmMapping *obs = observe_in(dir, "obs-grow", SHM_II);
    ShmMapping *rw = attach_in(dir, "obs-grow", SHM_II);
    CHECK(obs != rw);
    uint32_t cap = obs->hdr->table_cap;
    int64_t value;
    CHECK(shm_get_copy(ctx, obs, int_value(1), &value, sizeof(value), NULL, NULL) == SHM_MISS);
    ShmCtx *writer = shm_ctx_new(0);
    CHECK(writer);
    for (int64_t k = 0; k < 5000; k++)
        CHECK(shm_put_ttl(writer, rw, int_value(k), int_value(k * 3), 0) == SHM_OK);
    CHECK(obs->hdr->table_cap > cap);
    for (int64_t k = 0; k < 5000; k++)
        CHECK(shm_get_copy(ctx, obs, int_value(k), &value, sizeof(value), NULL, NULL) == SHM_OK &&
              value == k * 3);
    ShmHandle *h;
    CHECK(start_op(writer, rw, int_value(1), SHM_OP_WRITE, NULL, &h) == SHM_OK);
    CHECK(shm_rwlock_wrlock(h));
    shm_seqlock_write_begin(&rw->hdr->seq);
    ShmCtx *quick = shm_ctx_new(50);
    CHECK(quick);
    expect_status("own lane writing", shm_get_copy(quick, obs, int_value(1), &value, sizeof(value), NULL, NULL),
                  "timeout");
    shm_seqlock_write_end(&rw->hdr->seq);
    shm_rwlock_wrunlock(h);
    CHECK(shm_get_copy(quick, obs, int_value(1), &value, sizeof(value), NULL, NULL) == SHM_OK && value == 3);
    shm_ctx_free(quick);
    shm_ctx_free(writer);
    shm_detach(rw);
    shm_detach(obs);

    n = snprintf(path, sizeof(path), "%s/obs-set", dir);
    CHECK(n > 0 && (size_t)n < sizeof(path));
    ShmTable *table;
    CHECK(shm_attach_sharded(path, SHM_SS, &observe, &table) == SHM_OK);
    for (int i = 0; i < 16; i++) {
        char key[16], want[16];
        snprintf(key, sizeof(key), "k%d", i);
        snprintf(want, sizeof(want), "v%d", i);
        CHECK(shm_route_borrowed(table, str_value(key), &m) == SHM_OK && m->observe);
        expect_ss(ctx, m, key, want);
    }
    shm_table_free(table);

    m = observe_in(dir, "frozen", SHM_II);
    CHECK(shm_get_copy(ctx, m, int_value(1), &value, sizeof(value), NULL, NULL) == SHM_OK && value == 55);
    shm_detach(m);
    shm_ctx_free(ctx);
    CHECK(!shm_attached && registry_count() == 0);
}

/* A dead writer left seq odd: report it at once and leave it for a writer to recover. */
static void check_observe_stale(const char *path) {
    alarm(15);
    ShmMapping *m;
    CHECK(shm_attach(path, SHM_II, &observe, &m) == SHM_OK);
    uint32_t seq = __atomic_load_n(&m->hdr->seq, __ATOMIC_ACQUIRE);
    uint32_t wlock = __atomic_load_n(&m->hdr->wlock, __ATOMIC_ACQUIRE);
    CHECK(seq & 1);
    ShmCtx *ctx = shm_ctx_new(5000);
    CHECK(ctx);
    int64_t value;
    uint64_t t0 = shm_monotonic_ns();
    expect_status("get", shm_get_copy(ctx, m, int_value(1), &value, sizeof(value), NULL, NULL), "stale");
    expect_status("exists", shm_exists(ctx, m, int_value(1)), "stale");
    printf("%llu\n", (unsigned long long)(shm_monotonic_ns() - t0));
    CHECK(__atomic_load_n(&m->hdr->seq, __ATOMIC_ACQUIRE) == seq);
    CHECK(__atomic_load_n(&m->hdr->wlock, __ATOMIC_ACQUIRE) == wlock);
    CHECK(shm_ctx_release_all(ctx) == SHM_OK);
    shm_ctx_free(ctx);
    shm_detach(m);
    alarm(0);
}

static int cmp_u64(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return x < y ? -1 : x > y;
}

/* A live writer holds seq odd: each read ends at the lane deadline; print the median overshoot. */
static void check_observe_timeout(const char *path) {
    alarm(30);
    ShmMapping *m;
    CHECK(shm_attach(path, SHM_II, &observe, &m) == SHM_OK);
    uint32_t seq = __atomic_load_n(&m->hdr->seq, __ATOMIC_ACQUIRE);
    uint32_t wlock = __atomic_load_n(&m->hdr->wlock, __ATOMIC_ACQUIRE);
    CHECK(seq & 1);
    /* Short deadlines exercise the spin loop, longer ones also exercise sleep. */
    static const int64_t budgets[] = { 500000, 1000000, 20000000 };
    enum { TRIES = 21 };
    int64_t value;
    ShmCtx *ctx = shm_ctx_new(0);
    CHECK(ctx);
    for (size_t b = 0; b < sizeof(budgets) / sizeof(budgets[0]); b++) {
        uint64_t over[TRIES], budget_ns = budgets[b];
        CHECK(shm_ctx_set_timeout_ns(ctx, budgets[b]) == SHM_OK);
        for (int i = 0; i < TRIES; i++) {
            uint64_t t0 = shm_monotonic_ns();
            expect_status("get", shm_get_copy(ctx, m, int_value(1), &value, sizeof(value), NULL, NULL), "timeout");
            uint64_t spent = shm_monotonic_ns() - t0;
            CHECK(spent >= budget_ns);
            over[i] = spent - budget_ns;
        }
        qsort(over, TRIES, sizeof(over[0]), cmp_u64);
        printf("%s%llu", b ? " " : "", (unsigned long long)over[TRIES / 2]);
    }
    printf("\n");
    shm_ctx_free(ctx);
    CHECK(__atomic_load_n(&m->hdr->seq, __ATOMIC_ACQUIRE) == seq);
    CHECK(__atomic_load_n(&m->hdr->wlock, __ATOMIC_ACQUIRE) == wlock);
    shm_detach(m);
    alarm(0);
}

#define TORN_SIZE (256 * 1024)

struct TornWriter { ShmMapping *map; int puts, stop; };

static void *torn_writer(void *arg) {
    struct TornWriter *w = arg;
    ShmCtx *ctx = shm_ctx_new(0);
    CHECK(ctx);
    static char buf[TORN_SIZE];
    for (unsigned i = 0; !__atomic_load_n(&w->stop, __ATOMIC_RELAXED); i++) {
        memset(buf, 'a' + i % 26, sizeof(buf));
        ShmValue v = { .bytes = buf, .size = sizeof(buf) };
        CHECK(shm_put_ttl(ctx, w->map, str_value("big"), v, 0) == SHM_OK);
        __atomic_add_fetch(&w->puts, 1, __ATOMIC_RELEASE);
        if (i % 4 == 3) {  /* now and then room for a whole read on a slow machine */
            struct timespec gap = { 0, 100000 };
            nanosleep(&gap, NULL);
        }
    }
    shm_ctx_free(ctx);
    return NULL;
}

struct OddChurn { ShmMapping *map; int ready, stop; };

/* seq odd and moving with no lock holder: every stale check sees it move. */
static void *odd_churn(void *arg) {
    struct OddChurn *c = arg;
    uint32_t *seq = &c->map->hdr->seq;
    uint32_t s = __atomic_load_n(seq, __ATOMIC_ACQUIRE) | 1;
    __atomic_store_n(seq, s, __ATOMIC_RELEASE);
    __atomic_store_n(&c->ready, 1, __ATOMIC_RELEASE);
    while (!__atomic_load_n(&c->stop, __ATOMIC_RELAXED)) {
        s += 2;
        __atomic_store_n(seq, s, __ATOMIC_RELEASE);
    }
    __atomic_store_n(seq, s + 1, __ATOMIC_RELEASE);
    return NULL;
}

struct SeqChurn { ShmMapping *map; int ready, stop; };

static void *seq_churn(void *arg) {
    struct SeqChurn *c = arg;
    ShmCtx *ctx = shm_ctx_new(0);
    ShmHandle *h;
    CHECK(ctx && start_op(ctx, c->map, str_value("big"), SHM_OP_WRITE, NULL, &h) == SHM_OK);
    CHECK(shm_rwlock_wrlock(h));
    __atomic_store_n(&c->ready, 1, __ATOMIC_RELEASE);
    while (!__atomic_load_n(&c->stop, __ATOMIC_RELAXED)) {
        shm_seqlock_write_begin(&c->map->hdr->seq);
        shm_seqlock_write_end(&c->map->hdr->seq);
    }
    shm_rwlock_wrunlock(h);
    shm_ctx_free(ctx);
    return NULL;
}

/* Under a writer replacing a large value nonstop a read returns one whole version;
 * under a writer tearing every pass it ends at its deadline. Prints the number of
 * whole reads and the median overshoots in ns, the second with seq odd and moving. */
static void check_observe_torn(const char *path) {
    alarm(60);
    struct TornWriter w = { 0 };
    CHECK(shm_attach(path, SHM_SS, NULL, &w.map) == SHM_OK);
    ShmMapping *m;
    CHECK(shm_attach(path, SHM_SS, &observe, &m) == SHM_OK);
    pthread_t thread;
    CHECK(pthread_create(&thread, NULL, torn_writer, &w) == 0);
    while (__atomic_load_n(&w.puts, __ATOMIC_ACQUIRE) < 2) shm_rwlock_spin_pause();
    static char out[TORN_SIZE];
    int whole = 0;
    uint64_t phase_end = shm_monotonic_ns() + 5000000000ull;
    for (int i = 0; i < 300 && shm_monotonic_ns() < phase_end; i++) {
        ShmCtx *ctx = shm_ctx_new(100);
        CHECK(ctx);
        size_t len;
        ShmStatus status = shm_get_copy(ctx, m, str_value("big"), out, sizeof(out), &len, NULL);
        if (status != SHM_TIMEOUT) {
            expect_status("torn get", status, "ok");
            CHECK(len == TORN_SIZE);
            for (size_t j = 1; j < len; j++) CHECK(out[j] == out[0]);
            whole++;
        }
        shm_ctx_free(ctx);
    }
    __atomic_store_n(&w.stop, 1, __ATOMIC_RELAXED);
    CHECK(pthread_join(thread, NULL) == 0);
    CHECK(whole > 0);

    struct SeqChurn churn = { .map = w.map };
    CHECK(pthread_create(&thread, NULL, seq_churn, &churn) == 0);
    while (!__atomic_load_n(&churn.ready, __ATOMIC_ACQUIRE)) shm_rwlock_spin_pause();
    enum { TRIES = 7, BUDGET_MS = 2 };
    uint64_t over[TRIES];
    for (int i = 0; i < TRIES; i++) {
        ShmCtx *ctx = shm_ctx_new(BUDGET_MS);
        CHECK(ctx);
        size_t len;
        uint64_t t0 = shm_monotonic_ns();
        ShmStatus status = shm_get_copy(ctx, m, str_value("big"), out, sizeof(out), &len, NULL);
        uint64_t spent = shm_monotonic_ns() - t0;
        CHECK(status == SHM_TIMEOUT || (status == SHM_OK && len == TORN_SIZE));
        over[i] = spent > BUDGET_MS * 1000000ull ? spent - BUDGET_MS * 1000000ull : 0;
        shm_ctx_free(ctx);
    }
    __atomic_store_n(&churn.stop, 1, __ATOMIC_RELAXED);
    CHECK(pthread_join(thread, NULL) == 0);

    struct OddChurn odd = { .map = w.map };
    CHECK(pthread_create(&thread, NULL, odd_churn, &odd) == 0);
    while (!__atomic_load_n(&odd.ready, __ATOMIC_ACQUIRE)) shm_rwlock_spin_pause();
    uint64_t odd_over[TRIES];
    for (int i = 0; i < TRIES; i++) {
        ShmCtx *ctx = shm_ctx_new(1);
        CHECK(ctx);
        size_t len;
        uint64_t t0 = shm_monotonic_ns();
        ShmStatus status = shm_get_copy(ctx, m, str_value("big"), out, sizeof(out), &len, NULL);
        uint64_t spent = shm_monotonic_ns() - t0;
        CHECK(status == SHM_TIMEOUT || status == SHM_STALE);
        odd_over[i] = spent > 1000000ull ? spent - 1000000ull : 0;
        shm_ctx_free(ctx);
    }
    __atomic_store_n(&odd.stop, 1, __ATOMIC_RELAXED);
    CHECK(pthread_join(thread, NULL) == 0);

    qsort(over, TRIES, sizeof(over[0]), cmp_u64);
    qsort(odd_over, TRIES, sizeof(odd_over[0]), cmp_u64);
    printf("%d %llu %llu\n", whole, (unsigned long long)over[TRIES / 2],
           (unsigned long long)odd_over[TRIES / 2]);
    shm_detach(m);
    shm_detach(w.map);
    alarm(0);
}

/* Each key sits in the shard shm_route_index names, as Perl placed it. */
static void check_route_index(const char *dir, const char *name, ShmVariant variant, uint32_t legacy_shards) {
    char prefix[PATH_MAX];
    int n = snprintf(prefix, sizeof(prefix), "%s/%s", dir, name);
    CHECK(n > 0 && (size_t)n < sizeof(prefix));
    ShmTable *table;
    ShmAttachOptions options = { .legacy_shards = legacy_shards };
    CHECK(shm_attach_sharded(prefix, variant, &options, &table) == SHM_OK);
    ShmCtx *ctx = shm_ctx_new(0);
    CHECK(ctx);
    uint32_t shards = shm_table_shards(table), hits[64] = { 0 };
    CHECK(shards > 1 && shards <= 64);
    for (int i = 0; i < 200; i++) {
        char text[16];
        snprintf(text, sizeof(text), "r%d", i);
        ShmValue key = variant == SHM_SS || variant == SHM_SI ? str_value(text) : int_value(i);
        uint32_t idx = UINT32_MAX;
        ShmMapping *routed, *shard;
        CHECK(shm_route_index(table, key, &idx) == SHM_OK && idx < shards);
        CHECK(shm_route_borrowed(table, key, &routed) == SHM_OK);
        CHECK(shm_table_shard(table, idx, &shard) == SHM_OK && shard == routed);
        for (uint32_t s = 0; s < shards; s++) {
            CHECK(shm_table_shard(table, s, &shard) == SHM_OK);
            CHECK(shm_exists(ctx, shard, key) == (s == idx ? SHM_OK : SHM_MISS));
        }
        hits[idx]++;
    }
    for (uint32_t s = 0; s < shards; s++) CHECK(hits[s] > 0);
    ShmMapping *shard = (ShmMapping *)1;
    CHECK(shm_table_shard(table, shards, &shard) == SHM_INVALID && !shard);
    CHECK(shm_table_shard(NULL, 0, &shard) == SHM_INVALID);
    CHECK(shm_table_shard(table, 0, NULL) == SHM_INVALID);
    uint32_t idx;
    CHECK(shm_route_index(NULL, int_value(1), &idx) == SHM_INVALID);
    CHECK(shm_route_index(table, int_value(1), NULL) == SHM_INVALID);
    if (variant == SHM_SS || variant == SHM_SI) {
        ShmValue huge = { .bytes = "x", .size = (size_t)SHM_MAX_STR_LEN + 1 };
        CHECK(shm_route_index(table, huge, &idx) == SHM_TOO_LARGE);
    }
    shm_ctx_free(ctx);
    shm_table_free(table);
}

static pid_t reaped_pid(void) {
    pid_t child = fork();
    CHECK(child >= 0);
    if (!child) _exit(0);
    int wstatus;
    CHECK(waitpid(child, &wstatus, 0) == child);
    return child;
}

static void expect_writer(ShmMapping *m, uint32_t word, ShmWriterState want) {
    __atomic_store_n(&m->hdr->wlock, word, __ATOMIC_SEQ_CST);
    ShmWriterState got = (ShmWriterState)99;
    CHECK(shm_writer_state(m, &got) == SHM_OK);
    if (got != want) {
        fprintf(stderr, "wlock %#x: writer state %d, expected %d\n", word, (int)got, (int)want);
        exit(1);
    }
}

static void expect_recover(ShmCtx *ctx, ShmMapping *m, uint32_t word, int want_repaired) {
    __atomic_store_n(&m->hdr->seq, 7, __ATOMIC_SEQ_CST);
    __atomic_store_n(&m->hdr->wlock, word, __ATOMIC_SEQ_CST);
    uint32_t before = m->hdr->stat_recoveries;
    int repaired = -1;
    CHECK(shm_recover_writer(ctx, m, &repaired) == SHM_OK);
    if (repaired != want_repaired) {
        fprintf(stderr, "wlock %#x: repaired %d, expected %d\n", word, repaired, want_repaired);
        exit(1);
    }
    uint32_t wlock = __atomic_load_n(&m->hdr->wlock, __ATOMIC_SEQ_CST);
    uint32_t seq = __atomic_load_n(&m->hdr->seq, __ATOMIC_SEQ_CST);
    CHECK(want_repaired ? wlock == 0 && !(seq & 1) && seq > 7 && m->hdr->stat_recoveries == before + 1
                        : wlock == word && seq == 7 && m->hdr->stat_recoveries == before);
    __atomic_store_n(&m->hdr->seq, want_repaired ? seq : 8, __ATOMIC_SEQ_CST);
    __atomic_store_n(&m->hdr->wlock, 0, __ATOMIC_SEQ_CST);
}

struct Repairer { ShmMapping *map; pthread_barrier_t *start; int repaired; };

static void *repairer(void *arg) {
    struct Repairer *r = arg;
    ShmCtx *ctx = shm_ctx_new(0);
    CHECK(ctx);
    pthread_barrier_wait(r->start);
    CHECK(shm_recover_writer(ctx, r->map, &r->repaired) == SHM_OK);
    shm_ctx_free(ctx);
    return NULL;
}

/* Lanes racing on one dead lock: exactly one repairs it. */
static void check_repair_race(ShmMapping *m, uint32_t word) {
    enum { LANES = 8 };
    for (int round = 0; round < 50; round++) {
        __atomic_store_n(&m->hdr->wlock, word, __ATOMIC_SEQ_CST);
        pthread_barrier_t start;
        CHECK(pthread_barrier_init(&start, NULL, LANES) == 0);
        struct Repairer r[LANES];
        pthread_t threads[LANES];
        for (int i = 0; i < LANES; i++) {
            r[i] = (struct Repairer){ .map = m, .start = &start };
            CHECK(pthread_create(&threads[i], NULL, repairer, &r[i]) == 0);
        }
        int repaired = 0;
        for (int i = 0; i < LANES; i++) {
            CHECK(pthread_join(threads[i], NULL) == 0);
            repaired += r[i].repaired;
        }
        pthread_barrier_destroy(&start);
        if (repaired != 1) {
            fprintf(stderr, "wlock %#x round %d: %d lanes repaired\n", word, round, repaired);
            exit(1);
        }
        CHECK(__atomic_load_n(&m->hdr->wlock, __ATOMIC_SEQ_CST) == 0);
    }
}

struct LockChurn { ShmMapping *map; int ready, stop; };

static void *lock_churn(void *arg) {
    struct LockChurn *c = arg;
    ShmCtx *ctx = shm_ctx_new(0);
    CHECK(ctx);
    ShmHandle *h;
    CHECK(start_op(ctx, c->map, int_value(1), SHM_OP_WRITE, NULL, &h) == SHM_OK);
    __atomic_store_n(&c->ready, 1, __ATOMIC_RELEASE);
    while (!__atomic_load_n(&c->stop, __ATOMIC_RELAXED)) {
        CHECK(shm_rwlock_wrlock(h));
        shm_rwlock_wrunlock(h);
    }
    shm_ctx_free(ctx);
    return NULL;
}

/* A thread of ours cycling the lock never reads as a recycled pid. */
static void check_state_churn(ShmMapping *m) {
    struct LockChurn churn = { .map = m };
    pthread_t thread;
    CHECK(pthread_create(&thread, NULL, lock_churn, &churn) == 0);
    while (!__atomic_load_n(&churn.ready, __ATOMIC_ACQUIRE)) shm_rwlock_spin_pause();
    unsigned counts[4] = { 0 };
    uint64_t end = shm_monotonic_ns() + 300000000ull;
    while (shm_monotonic_ns() < end || !counts[SHM_WRITER_LIVE]) {
        ShmWriterState state;
        CHECK(shm_writer_state(m, &state) == SHM_OK && (unsigned)state < 4);
        counts[state]++;
    }
    __atomic_store_n(&churn.stop, 1, __ATOMIC_RELAXED);
    CHECK(pthread_join(thread, NULL) == 0);
    if (counts[SHM_WRITER_RECYCLED] || counts[SHM_WRITER_DEAD]) {
        fprintf(stderr, "churn: none %u live %u dead %u recycled %u\n", counts[0], counts[1], counts[2], counts[3]);
        exit(1);
    }
}

static void check_lock_tools(const char *dir) {
    CHECK(shm_api_version() == 6);
    check_route_index(dir, "tools-split", SHM_SS, 0);
    check_route_index(dir, "tools-legacy", SHM_II, 4);

    char path[PATH_MAX];
    int n = snprintf(path, sizeof(path), "%s/tools", dir);
    CHECK(n > 0 && (size_t)n < sizeof(path));
    ShmMapping *m, *obs;
    CHECK(shm_attach(path, SHM_II, NULL, &m) == SHM_OK);
    ShmAttachOptions observe = { .flags = SHM_ATTACH_OBSERVE };
    CHECK(shm_attach(path, SHM_II, &observe, &obs) == SHM_OK && obs != m);
    struct stat st;
    CHECK(stat(path, &st) == 0);
    uint64_t dev = 0, ino = 0;
    CHECK(shm_mapping_file(m, &dev, &ino) == SHM_OK && dev == (uint64_t)st.st_dev && ino == (uint64_t)st.st_ino);
    CHECK(shm_mapping_file(obs, &dev, &ino) == SHM_OK && dev == (uint64_t)st.st_dev && ino == (uint64_t)st.st_ino);
    CHECK(shm_mapping_file(NULL, &dev, &ino) == SHM_INVALID);
    CHECK(shm_mapping_file(m, NULL, &ino) == SHM_INVALID && shm_mapping_file(m, &dev, NULL) == SHM_INVALID);

    uint32_t dead = SHM_RWLOCK_WR((uint32_t)reaped_pid());
    uint32_t live = SHM_RWLOCK_WR((uint32_t)getppid());
    uint32_t own = SHM_RWLOCK_WR((uint32_t)getpid());
    expect_writer(m, 0, SHM_WRITER_NONE);
    expect_writer(m, live, SHM_WRITER_LIVE);
    expect_writer(m, dead, SHM_WRITER_DEAD);
    expect_writer(m, SHM_RWLOCK_WR(0), SHM_WRITER_DEAD);
    expect_writer(m, own, SHM_WRITER_RECYCLED);
    ShmWriterState state;
    CHECK(shm_writer_state(obs, &state) == SHM_OK && state == SHM_WRITER_RECYCLED);
    CHECK(shm_writer_state(NULL, &state) == SHM_INVALID && shm_writer_state(m, NULL) == SHM_INVALID);
    __atomic_store_n(&m->hdr->wlock, 0, __ATOMIC_SEQ_CST);

    ShmCtx *ctx = shm_ctx_new(0), *other = shm_ctx_new(0);
    CHECK(ctx && other);
    ShmHandle *h;
    CHECK(start_op(ctx, m, int_value(1), SHM_OP_WRITE, NULL, &h) == SHM_OK);
    CHECK(shm_rwlock_wrlock(h));
    uint32_t held = __atomic_load_n(&m->hdr->wlock, __ATOMIC_SEQ_CST);
    CHECK(held == own);
    CHECK(shm_writer_state(m, &state) == SHM_OK && state == SHM_WRITER_LIVE);
    int repaired = -1;
    CHECK(shm_recover_writer(ctx, m, &repaired) == SHM_OK && repaired == 0);
    CHECK(shm_recover_writer(other, m, &repaired) == SHM_OK && repaired == 0);
    CHECK(__atomic_load_n(&m->hdr->wlock, __ATOMIC_SEQ_CST) == held);
    shm_rwlock_wrunlock(h);
    CHECK(shm_writer_state(m, &state) == SHM_OK && state == SHM_WRITER_NONE);

    expect_recover(ctx, m, 0, 0);
    expect_recover(ctx, m, live, 0);
    expect_recover(ctx, m, dead, 1);
    expect_recover(ctx, m, SHM_RWLOCK_WR(0), 1);
    expect_recover(ctx, m, own, 1);
    __atomic_store_n(&m->hdr->wlock, dead, __ATOMIC_SEQ_CST);
    CHECK(shm_recover_writer(other, obs, &repaired) == SHM_READONLY && repaired == 0);
    CHECK(__atomic_load_n(&m->hdr->wlock, __ATOMIC_SEQ_CST) == dead);
    CHECK(shm_recover_writer(NULL, m, &repaired) == SHM_INVALID);
    CHECK(shm_recover_writer(ctx, NULL, &repaired) == SHM_INVALID);
    CHECK(shm_recover_writer(ctx, m, NULL) == SHM_INVALID);
    __atomic_store_n(&m->hdr->wlock, 0, __ATOMIC_SEQ_CST);
    shm_ctx_free(other);

    check_repair_race(m, dead);
    check_repair_race(m, own);
    check_state_churn(m);
    CHECK(shm_put_ttl(ctx, m, int_value(1), int_value(91), 0) == SHM_OK);
    shm_ctx_free(ctx);

    char fresh[PATH_MAX];
    n = snprintf(fresh, sizeof(fresh), "%s.fresh", path);
    CHECK(n > 0 && (size_t)n < sizeof(fresh));
    int fd = open(fresh, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    CHECK(fd >= 0);
    close(fd);
    CHECK(rename(fresh, path) == 0);
    CHECK(stat(path, &st) == 0);
    CHECK(shm_mapping_file(m, &dev, &ino) == SHM_OK && !(dev == (uint64_t)st.st_dev && ino == (uint64_t)st.st_ino));
    shm_detach(obs);
    shm_detach(m);
    CHECK(!shm_attached && registry_count() == 0);
}

/* A lane past its deadline before it locks still takes a free lock, and still
 * times out on a held one. */
static int alrm_blocked(void) {
    sigset_t mask;
    CHECK(pthread_sigmask(SIG_BLOCK, NULL, &mask) == 0);
    return sigismember(&mask, SIGALRM);
}

/* A write holds signals as it takes the lock if one is pending, and at its next
 * check once one arrives. */
static void check_pending_signal(const char *path) {
    alarm(15);
    ShmMapping *m;
    CHECK(shm_attach(path, SHM_II, NULL, &m) == SHM_OK);
    ShmCtx *ctx = shm_ctx_new(0);
    CHECK(ctx);
    ShmHandle *h;
    CHECK(start_op(ctx, m, int_value(1), SHM_OP_WRITE, NULL, &h) == SHM_OK);
    volatile int pending = 0;
    h->ctx.sig_count = &pending;
    for (int before = 0; before < 2; before++) {
        pending = before;
        CHECK(shm_rwlock_wrlock(h));
        CHECK(h->ctx.sig_held == before && alrm_blocked() == before);
        pending = 1;
        shm_sig_check(h);
        CHECK(h->ctx.sig_held && alrm_blocked());
        shm_rwlock_wrunlock(h);
        CHECK(!h->ctx.sig_held && !alrm_blocked());
    }
    h->ctx.sig_count = &shm_sig_none;
    shm_ctx_free(ctx);
    shm_detach(m);
}

static void check_late_lock(const char *path) {
    alarm(15);
    ShmMapping *m;
    CHECK(shm_attach(path, SHM_II, NULL, &m) == SHM_OK);
    ShmCtx *late = shm_ctx_new(0), *holder = shm_ctx_new(0);
    CHECK(late && holder);
    ShmHandle *h, *held;
    for (int write = 0; write < 2; write++) {
        CHECK(start_op(late, m, int_value(1), SHM_OP_WRITE, NULL, &h) == SHM_OK);
        h->ctx.deadline_ns = shm_monotonic_ns() - 1;
        if (write) {
            CHECK(shm_rwlock_wrlock(h));
            CHECK(__atomic_load_n(&m->hdr->wlock, __ATOMIC_SEQ_CST) == SHM_RWLOCK_WR((uint32_t)getpid()));
            shm_rwlock_wrunlock(h);
        } else {
            CHECK(shm_rwlock_rdlock(h));
            shm_rwlock_rdunlock(h);
        }
        CHECK(h->ctx.error == 0);

        CHECK(start_op(holder, m, int_value(1), SHM_OP_WRITE, NULL, &held) == SHM_OK);
        CHECK(shm_rwlock_wrlock(held));
        CHECK(start_op(late, m, int_value(1), SHM_OP_WRITE, NULL, &h) == SHM_OK);
        h->ctx.deadline_ns = shm_monotonic_ns() - 1;
        CHECK(!(write ? shm_rwlock_wrlock(h) : shm_rwlock_rdlock(h)));
        CHECK(h->ctx.error == ETIMEDOUT);
        shm_rwlock_wrunlock(held);
    }
    int64_t value;
    CHECK(shm_incr_by(late, m, int_value(1), 5, &value) == SHM_OK && value == 5);
    CHECK(shm_ctx_set_timeout_ns(late, 500001) == SHM_OK);
    uint64_t before = shm_monotonic_ns();
    CHECK(start_op(late, m, int_value(1), SHM_OP_READ, NULL, &h) == SHM_OK);
    CHECK(before + 500001 <= h->ctx.deadline_ns && h->ctx.deadline_ns <= shm_monotonic_ns() + 500001);
    CHECK(shm_ctx_set_timeout_ns(late, INT64_MAX) == SHM_OK);
    CHECK(shm_get_copy(late, m, int_value(1), &value, sizeof(value), NULL, NULL) == SHM_OK && value == 5);
    CHECK(h->ctx.deadline_ns >= (uint64_t)INT64_MAX);
    CHECK(deadline_after(UINT64_MAX - INT64_MAX + 1, INT64_MAX) == UINT64_MAX);
    CHECK(shm_ctx_set_timeout_ns(late, 0) == SHM_OK);
    shm_ctx_free(holder);
    shm_ctx_free(late);
    shm_detach(m);
}

static void hold_lock(const char *path, int write) {
    ShmMapping *map;
    CHECK(shm_attach(path, SHM_II, NULL, &map) == SHM_OK);
    /* Many occupied slots exercise the writer's /proc probe loop after its
     * drain futex times out. Leave slots for the waiting process. */
    unsigned lanes = write ? 1 : SHM_READER_SLOTS * 3 / 4;
    for (unsigned i = 0; i < lanes; i++) {
        ShmCtx *ctx = shm_ctx_new(0);
        ShmHandle *h;
        CHECK(ctx && start_op(ctx, map, int_value(1), write ? SHM_OP_WRITE : SHM_OP_READ, NULL, &h) == SHM_OK);
        if (write) {
            CHECK(shm_rwlock_wrlock(h));
            shm_seqlock_write_begin(&map->hdr->seq);
        } else {
            CHECK(shm_rwlock_rdlock(h));
        }
    }
    puts("ready");
    CHECK(fflush(stdout) == 0);
    for (;;) pause();
}

static void hold_attachment(const char *path) {
    ShmMapping *map;
    CHECK(shm_attach(path, SHM_II, NULL, &map) == SHM_OK);
    puts("ready");
    CHECK(fflush(stdout) == 0);
    CHECK(getchar() == EOF);
    shm_detach(map);
}

enum TimeoutOp { TIME_GET, TIME_EXISTS, TIME_PUT, TIME_ADD, TIME_DELETE, TIME_INCR, TIME_CAS };

static void check_timed_op(ShmCtx *ctx, ShmMapping *map, enum TimeoutOp op, uint64_t budget) {
    enum { TRIES = 21 };
    uint64_t elapsed[TRIES];
    ShmValue key = int_value(1);
    int64_t value;
    for (int i = 0; i < TRIES; i++) {
        uint64_t start = shm_monotonic_ns();
        ShmStatus status;
        switch (op) {
        case TIME_GET:    status = shm_get_copy(ctx, map, key, &value, sizeof(value), NULL, NULL); break;
        case TIME_EXISTS: status = shm_exists(ctx, map, key); break;
        case TIME_PUT:    status = shm_put_ttl(ctx, map, key, int_value(99), 0); break;
        case TIME_ADD:    status = shm_add_ttl(ctx, map, int_value(5), int_value(99), 0); break;
        case TIME_DELETE: status = shm_delete(ctx, map, key); break;
        case TIME_INCR:   status = shm_incr_by(ctx, map, int_value(5), 1, &value); break;
        case TIME_CAS:    status = shm_cas_i64(ctx, map, key, 17, 99); break;
        default: abort();
        }
        elapsed[i] = shm_monotonic_ns() - start;
        CHECK(status == SHM_TIMEOUT);
    }
    qsort(elapsed, TRIES, sizeof(elapsed[0]), cmp_u64);
    CHECK(elapsed[0] >= budget);
    printf(" %llu %llu", (unsigned long long)(elapsed[TRIES / 2] - budget),
           (unsigned long long)(elapsed[TRIES - 1] - budget));
}

static void check_timeout(const char *path, int writer) {
    alarm(15);
    ShmMapping *map;
    CHECK(shm_attach(path, SHM_II, NULL, &map) == SHM_OK);
    ShmCtx *ctx = shm_ctx_new(250);
    CHECK(ctx);
    ShmValue key = int_value(1);
    int64_t value;
    uint32_t held_wlock = __atomic_load_n(&map->hdr->wlock, __ATOMIC_ACQUIRE);
    uint32_t held_seq = __atomic_load_n(&map->hdr->seq, __ATOMIC_ACQUIRE);
    if (writer) {
        CHECK(shm_get_copy(ctx, map, key, &value, sizeof(value), NULL, NULL) == SHM_TIMEOUT);
        CHECK(shm_exists(ctx, map, key) == SHM_TIMEOUT);
        CHECK(shm_incr_by(ctx, map, key, 1, &value) == SHM_TIMEOUT);
    }
    CHECK(shm_put_ttl(ctx, map, key, int_value(99), 0) == SHM_TIMEOUT);
    CHECK(shm_add_ttl(ctx, map, int_value(5), int_value(99), 0) == SHM_TIMEOUT);
    const int64_t budgets[] = { 500000, 2000000 };
    for (size_t b = 0; b < sizeof(budgets) / sizeof(budgets[0]); b++) {
        CHECK(shm_ctx_set_timeout_ns(ctx, budgets[b]) == SHM_OK);
        if (!writer) {
            CHECK(shm_get_copy(ctx, map, key, &value, sizeof(value), NULL, NULL) == SHM_OK && value == 17);
            CHECK(shm_exists(ctx, map, key) == SHM_OK);
        }
        for (int op = writer ? TIME_GET : TIME_PUT; op <= TIME_CAS; op++)
            check_timed_op(ctx, map, op, budgets[b]);
    }
    if (writer) {
        CHECK(shm_ctx_set_timeout_ns(ctx, 1000000) == SHM_OK);
        CHECK(shm_ctx_set_timeout_ns(ctx, -1) == SHM_INVALID);
        CHECK(shm_ctx_set_timeout_ns(NULL, 0) == SHM_INVALID);
        check_timed_op(ctx, map, TIME_GET, 1000000);
        CHECK(shm_ctx_set_timeout_ns(ctx, 0) == SHM_OK);
        uint64_t start = shm_monotonic_ns();
        CHECK(shm_get_copy(ctx, map, key, &value, sizeof(value), NULL, NULL) == SHM_TIMEOUT);
        uint64_t spent = shm_monotonic_ns() - start;
        CHECK(spent >= 200000000 && spent < 2500000000ull);
        CHECK(__atomic_load_n(&map->hdr->wlock, __ATOMIC_ACQUIRE) == held_wlock);
    } else {
        CHECK(__atomic_load_n(&map->hdr->wlock, __ATOMIC_ACQUIRE) == 0);
        CHECK(shm_get_copy(ctx, map, key, &value, sizeof(value), NULL, NULL) == SHM_OK && value == 17);
        CHECK(shm_exists(ctx, map, int_value(5)) == SHM_MISS);
    }
    CHECK(__atomic_load_n(&map->hdr->seq, __ATOMIC_ACQUIRE) == held_seq);
    puts("");
    CHECK(shm_ctx_release_all(ctx) == SHM_OK);
    shm_ctx_free(ctx);
    shm_detach(map);
    CHECK(registry_count() == 0);
    alarm(0);
}

int main(int argc, char **argv) {
    CHECK(argc == 3 || argc == 4);
    if (!strcmp(argv[1], "registry")) check_registry(argv[2]);
    else if (!strcmp(argv[1], "route-detach")) check_route_detach(argv[2]);
    else if (!strcmp(argv[1], "attach-frozen")) check_attach_frozen(argv[2]);
    else if (!strcmp(argv[1], "odd-frozen")) check_odd_frozen(argv[2]);
    else if (!strcmp(argv[1], "attach-status") && argc == 4) check_attach_status(argv[2], argv[3]);
    else if (!strcmp(argv[1], "sharded-status") && argc == 4) check_sharded_status(argv[2], argv[3]);
    else if (!strcmp(argv[1], "invalid-mutators")) check_invalid_mutators(argv[2]);
    else if (!strcmp(argv[1], "add")) check_add(argv[2]);
    else if (!strcmp(argv[1], "lock-tools")) check_lock_tools(argv[2]);
    else if (!strcmp(argv[1], "late-lock")) check_late_lock(argv[2]);
    else if (!strcmp(argv[1], "pending-signal")) check_pending_signal(argv[2]);
#ifdef __linux__
    else if (!strcmp(argv[1], "reaped-holder")) check_reaped_holder(argv[2]);
#else
    else if (!strcmp(argv[1], "reaped-holder")) return 0;
#endif
    else if (!strcmp(argv[1], "observe")) check_observe(argv[2]);
    else if (!strcmp(argv[1], "observe-stale")) check_observe_stale(argv[2]);
    else if (!strcmp(argv[1], "observe-timeout")) check_observe_timeout(argv[2]);
    else if (!strcmp(argv[1], "observe-torn")) check_observe_torn(argv[2]);
    else if (!strcmp(argv[1], "add-race") && argc == 4) check_add_race(argv[2], argv[3]);
    else if (!strcmp(argv[1], "attach-race")) check_attach_race(argv[2]);
    else if (!strcmp(argv[1], "attach")) hold_attachment(argv[2]);
    else if (!strcmp(argv[1], "writer")) hold_lock(argv[2], 1);
    else if (!strcmp(argv[1], "reader")) hold_lock(argv[2], 0);
    else if (!strcmp(argv[1], "writer-timeout")) check_timeout(argv[2], 1);
    else if (!strcmp(argv[1], "reader-timeout")) check_timeout(argv[2], 0);
    else CHECK(0);
    return 0;
}
