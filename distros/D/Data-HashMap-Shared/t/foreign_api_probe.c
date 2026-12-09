#include "shm_api.c"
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
    "timeout", "again", "invalid", "nomem", "io", "readonly" };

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

static void hold_lock(const char *path, int write) {
    ShmMapping *map;
    CHECK(shm_attach(path, SHM_II, NULL, &map) == SHM_OK);
    ShmCtx *ctx = shm_ctx_new(0);
    ShmHandle *h;
    CHECK(ctx && start_op(ctx, map, int_value(1), write ? SHM_OP_WRITE : SHM_OP_READ, NULL, &h) == SHM_OK);
    if (write) {
        CHECK(shm_rwlock_wrlock(h));
        shm_seqlock_write_begin(&map->hdr->seq);
    } else {
        CHECK(shm_rwlock_rdlock(h));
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

static void check_timeout(const char *path, int writer) {
    alarm(15);
    ShmMapping *map;
    CHECK(shm_attach(path, SHM_II, NULL, &map) == SHM_OK);
    ShmCtx *ctx = shm_ctx_new(250);
    CHECK(ctx);
    ShmValue key = int_value(1);
    int64_t value;
    if (writer) {
        CHECK(shm_get_copy(ctx, map, key, &value, sizeof(value), NULL, NULL) == SHM_TIMEOUT);
        CHECK(shm_exists(ctx, map, key) == SHM_TIMEOUT);
        CHECK(shm_incr_by(ctx, map, key, 1, &value) == SHM_TIMEOUT);
    }
    CHECK(shm_put_ttl(ctx, map, key, int_value(99), 0) == SHM_TIMEOUT);
    if (!writer) {
        CHECK(__atomic_load_n(&map->hdr->wlock, __ATOMIC_ACQUIRE) == 0);
        CHECK(shm_get_copy(ctx, map, key, &value, sizeof(value), NULL, NULL) == SHM_OK && value == 17);
    }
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
    else if (!strcmp(argv[1], "attach-race")) check_attach_race(argv[2]);
    else if (!strcmp(argv[1], "attach")) hold_attachment(argv[2]);
    else if (!strcmp(argv[1], "writer")) hold_lock(argv[2], 1);
    else if (!strcmp(argv[1], "reader")) hold_lock(argv[2], 0);
    else if (!strcmp(argv[1], "writer-timeout")) check_timeout(argv[2], 1);
    else if (!strcmp(argv[1], "reader-timeout")) check_timeout(argv[2], 0);
    else CHECK(0);
    return 0;
}
