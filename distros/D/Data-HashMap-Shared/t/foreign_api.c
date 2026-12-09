#include "shm_api.h"

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define CHECK(expr) do { if (!(expr)) { \
    fprintf(stderr, "%s:%d: %s\n", __FILE__, __LINE__, #expr); exit(1); \
} } while (0)

enum { THREADS = 32, SHARDS = 4, SETS = 8 };
static ShmTable *tables[SETS];
static ShmMapping *fast;
static const ShmVariant variants[] = { SHM_II, SHM_IS, SHM_SI, SHM_SS };
static pthread_barrier_t workers_ready;
static pthread_barrier_t workers_release;

static ShmValue integer(int64_t value) {
    ShmValue v = { .integer = value };
    return v;
}

static ShmValue bytes(const void *value, size_t len) {
    ShmValue v = { .bytes = value, .size = len };
    return v;
}

static int string_keys(ShmVariant variant) { return variant == SHM_SI || variant == SHM_SS; }
static int string_values(ShmVariant variant) { return variant == SHM_IS || variant == SHM_SS; }

static ShmMapping *find(ShmTable *table, ShmValue key) {
    ShmMapping *map;
    CHECK(shm_route(table, key, &map) == SHM_OK);
    return map;
}

static int64_t get_int(ShmCtx *ctx, ShmMapping *map, ShmValue key) {
    int64_t value;
    size_t len;
    CHECK(shm_get_copy(ctx, map, key, &value, sizeof(value), &len, NULL) == SHM_OK);
    CHECK(len == sizeof(value));
    return value;
}

static void get_bytes(ShmCtx *ctx, ShmMapping *map, ShmValue key, const char *expected, size_t size) {
    unsigned char value[64];
    size_t len;
    CHECK(size <= sizeof(value));
    CHECK(shm_get_copy(ctx, map, key, NULL, 0, &len, NULL) == SHM_TOO_LARGE);
    CHECK(len == size);
    CHECK(shm_get_copy(ctx, map, key, value, sizeof(value), &len, NULL) == SHM_OK);
    CHECK(len == size && memcmp(value, expected, len) == 0);
}

static void *worker(void *arg) {
    int thread = *(int *)arg;
    ShmCtx *ctx = shm_ctx_new(0);
    CHECK(ctx);
    char name[32], payload[32];
    size_t name_len = (size_t)snprintf(name, sizeof(name), "thread-%d", thread);
    size_t payload_len = (size_t)snprintf(payload, sizeof(payload), "payload-%d", thread);
    for (int i = 0; i < SETS; i++) {
        ShmVariant variant = variants[i % 4];
        ShmValue seed = string_keys(variant) ? bytes("seed\0key", 8) : integer(42);
        ShmMapping *borrowed;
        CHECK(shm_route_borrowed(tables[i], seed, &borrowed) == SHM_OK);
        CHECK(shm_exists(ctx, borrowed, seed) == SHM_OK);
        if (string_values(variant)) get_bytes(ctx, borrowed, seed, "seed\0value", 10);
        else CHECK(get_int(ctx, borrowed, seed) == 17);

        ShmValue key = string_keys(variant) ? bytes(name, name_len) : integer(1000 + thread);
        ShmMapping *map = find(tables[i], key);
        ShmValue value = string_values(variant) ? bytes(payload, payload_len) : integer(100 + thread);
        CHECK(shm_put_ttl(ctx, map, key, value, 0) == SHM_OK);
        if (string_values(variant)) get_bytes(ctx, map, key, payload, payload_len);
        else {
            int64_t added;
            CHECK(shm_incr_by(ctx, map, key, 3, &added) == SHM_OK && added == 103 + thread);
            CHECK(shm_cas_i64(ctx, map, key, 0, 1) == SHM_MISS);
            CHECK(shm_cas_i64(ctx, map, key, added, added + 1) == SHM_OK);
        }
        shm_detach(map);
    }
    int64_t added;
    CHECK(shm_incr_by(ctx, fast, integer(1), 1, &added) == SHM_OK);
    CHECK(shm_ctx_slots_in_use(ctx) >= SETS + 1);
    CHECK(shm_ctx_slots_in_use(ctx) <= SETS * 2 + 1);
    pthread_barrier_wait(&workers_ready);
    pthread_barrier_wait(&workers_release);
    CHECK(shm_ctx_release_all(ctx) == SHM_OK);
    CHECK(shm_ctx_slots_in_use(ctx) == 0);
    shm_ctx_free(ctx);
    return NULL;
}

static void path_join(char path[PATH_MAX], const char *dir, const char *name) {
    int n = snprintf(path, PATH_MAX, "%s/%s", dir, name);
    CHECK(n > 0 && n < PATH_MAX);
}

static ShmMapping *open_file(const char *dir, const char *name, ShmVariant variant) {
    char path[PATH_MAX];
    path_join(path, dir, name);
    ShmMapping *map;
    CHECK(shm_attach(path, variant, NULL, &map) == SHM_OK);
    return map;
}

static void check_mapping_count(const char *dir, int expected) {
    int count = 0;
    FILE *maps = fopen("/proc/self/maps", "r");
    CHECK(maps);
    char line[PATH_MAX + 256];
    while (fgets(line, sizeof(line), maps))
        if (strstr(line, dir) && strstr(line, "/set-")) count++;
    fclose(maps);
    CHECK(count == expected);
}

struct RouteLifetime {
    ShmTable *table;
    pthread_barrier_t barrier;
};

static void *route_then_read(void *arg) {
    struct RouteLifetime *test = arg;
    ShmMapping *map = find(test->table, integer(42));
    pthread_barrier_wait(&test->barrier);
    pthread_barrier_wait(&test->barrier);

    ShmCtx *ctx = shm_ctx_new(0);
    CHECK(ctx && get_int(ctx, map, integer(42)) == 17);
    shm_detach(map);
    shm_ctx_free(ctx);
    return NULL;
}

static void check_route_lifetime(const char *dir) {
    char path[PATH_MAX];
    path_join(path, dir, "set-0");
    struct RouteLifetime test;
    CHECK(pthread_barrier_init(&test.barrier, NULL, 2) == 0);
    for (int i = 0; i < 128; i++) {
        CHECK(shm_attach_sharded(path, SHM_II, NULL, &test.table) == SHM_OK);
        ShmMapping *other = find(test.table, integer(42));
        pthread_t thread;
        CHECK(pthread_create(&thread, NULL, route_then_read, &test) == 0);
        pthread_barrier_wait(&test.barrier);
        shm_detach(other);
        shm_table_free(test.table);
        pthread_barrier_wait(&test.barrier);
        CHECK(pthread_join(thread, NULL) == 0);
    }
    CHECK(pthread_barrier_destroy(&test.barrier) == 0);
    check_mapping_count(dir, 0);
}

static size_t count_slots(const char *dir, const char *name) {
    char path[PATH_MAX];
    path_join(path, dir, name);
    int fd = open(path, O_RDONLY);
    CHECK(fd >= 0);
    uint64_t slots_off;
    CHECK(pread(fd, &slots_off, sizeof(slots_off), 80) == sizeof(slots_off));
    uint32_t slots[1024][4];
    CHECK(pread(fd, slots, sizeof(slots), (off_t)slots_off) == sizeof(slots));
    CHECK(close(fd) == 0);
    size_t count = 0;
    for (size_t i = 0; i < 1024; i++)
        if (slots[i][0] == (uint32_t)getpid()) count++;
    return count;
}

static size_t count_thread_slots(const char *dir) {
    size_t total = count_slots(dir, "fast");
    CHECK(total <= THREADS);
    for (int i = 0; i < SETS; i++) {
        for (int shard = 0; shard < SHARDS; shard++) {
            char name[32];
            snprintf(name, sizeof(name), "set-%d.%d", i, shard);
            size_t count = count_slots(dir, name);
            CHECK(count <= THREADS);
            total += count;
        }
    }
    return total;
}

static void check_slot_limit(const char *dir) {
    ShmMapping *map = open_file(dir, "slots", SHM_II);
    ShmCtx *ctxs[1024];
    int64_t result;
    for (size_t i = 0; i < 1024; i++) {
        ctxs[i] = shm_ctx_new(0);
        CHECK(ctxs[i]);
        CHECK(shm_incr_by(ctxs[i], map, integer(1), 0, &result) == SHM_OK);
        CHECK(shm_ctx_slots_in_use(ctxs[i]) == 1);
    }
    CHECK(count_slots(dir, "slots") == 1024);
    ShmCtx *extra = shm_ctx_new(0);
    CHECK(extra);
    CHECK(shm_incr_by(extra, map, integer(1), 0, &result) == SHM_AGAIN);
    CHECK(shm_put_ttl(extra, map, integer(1), integer(10), 0) == SHM_AGAIN);
    CHECK(shm_exists(extra, map, integer(1)) == SHM_OK);
    CHECK(shm_ctx_slots_in_use(extra) == 0);
    CHECK(shm_ctx_release_all(ctxs[0]) == SHM_OK);
    CHECK(shm_incr_by(extra, map, integer(1), 1, &result) == SHM_OK && result == 1);
    CHECK(shm_ctx_slots_in_use(extra) == 1);
    for (size_t i = 0; i < 1024; i++) shm_ctx_free(ctxs[i]);
    shm_ctx_free(extra);
    CHECK(count_slots(dir, "slots") == 0);
    shm_detach(map);
}

static void check_attach_failures(const char *dir) {
    const char *names[] = { "missing", "truncated", "wrong-version", "wrong-size", "fast-link" };
    ShmStatus expected[] = { SHM_MISS, SHM_CORRUPT, SHM_INCOMPATIBLE, SHM_CORRUPT, SHM_INVALID };
    for (size_t i = 0; i < sizeof(names) / sizeof(*names); i++) {
        char path[PATH_MAX];
        path_join(path, dir, names[i]);
        ShmMapping *map = NULL;
        CHECK(shm_attach(path, SHM_II, NULL, &map) == expected[i]);
        CHECK(!map);
    }
    char path[PATH_MAX];
    path_join(path, dir, "fast");
    struct stat st;
    CHECK(stat(path, &st) == 0);
    ShmAttachOptions options = {
        .flags = SHM_ATTACH_EXPECT_INODE, .expected_dev = st.st_dev, .expected_ino = st.st_ino,
    };
    ShmMapping *map;
    CHECK(shm_attach(path, SHM_II, &options, &map) == SHM_OK && map == fast);
    shm_detach(map);
    options.expected_ino++;
    CHECK(shm_attach(path, SHM_II, &options, &map) == SHM_INCOMPATIBLE);
    CHECK(shm_attach(path, SHM_SS, NULL, &map) == SHM_INCOMPATIBLE);
}

static void check_policies(ShmCtx *ctx, const char *dir) {
    ShmMapping *map = open_file(dir, "lru", SHM_SS);
    ShmValue hot = bytes("hot", 3), cold = bytes("cold", 4), new = bytes("new", 3);
    get_bytes(ctx, map, hot, "hot_value", 9);
    CHECK(shm_put_ttl(ctx, map, new, new, 0) == SHM_OK);
    CHECK(shm_exists(ctx, map, cold) == SHM_MISS);
    CHECK(shm_exists(ctx, map, hot) == SHM_OK);
    CHECK(shm_delete(ctx, map, new) == SHM_OK);
    CHECK(shm_delete(ctx, map, new) == SHM_MISS);
    shm_detach(map);

    map = open_file(dir, "ttl", SHM_II);
    CHECK(shm_put_ttl(ctx, map, integer(1), integer(11), 1) == SHM_OK);
    CHECK(shm_put_ttl(ctx, map, integer(2), integer(22), 0) == SHM_OK);
    sleep(2);
    CHECK(shm_exists(ctx, map, integer(1)) == SHM_MISS);
    CHECK(get_int(ctx, map, integer(2)) == 22);
    shm_detach(map);

    char path[PATH_MAX];
    path_join(path, dir, "frozen");
    ShmAttachOptions options = { .flags = SHM_ATTACH_READONLY };
    CHECK(shm_attach(path, SHM_II, NULL, &map) == SHM_READONLY);
    CHECK(shm_attach(path, SHM_II, &options, &map) == SHM_OK);
    CHECK(get_int(ctx, map, integer(1)) == 55);
    CHECK(shm_put_ttl(ctx, map, integer(1), integer(0), 0) == SHM_READONLY);
    shm_detach(map);
}

int main(int argc, char **argv) {
    CHECK(argc == 2 && shm_api_version() == SHM_API_VERSION);
    const char *dir = argv[1];
    for (int i = 0; i < SETS; i++) {
        char name[20], path[PATH_MAX];
        snprintf(name, sizeof(name), "set-%d", i);
        path_join(path, dir, name);
        ShmVariant variant = variants[i % 4];
        ShmAttachOptions options = { .legacy_shards = SHARDS };
        if (i >= 4) CHECK(shm_attach_sharded(path, variant, NULL, &tables[i]) == SHM_INCOMPATIBLE);
        CHECK(shm_attach_sharded(path, variant, i >= 4 ? &options : NULL, &tables[i]) == SHM_OK);
        CHECK(shm_table_shards(tables[i]) == SHARDS);
        ShmTable *other;
        CHECK(shm_attach_sharded(path, variant, i >= 4 ? &options : NULL, &other) == SHM_OK);
        ShmValue seed = string_keys(variant) ? bytes("seed\0key", 8) : integer(42);
        ShmMapping *map = find(tables[i], seed);
        ShmMapping *same = find(other, seed);
        CHECK(map == same);
        shm_detach(same);
        shm_detach(map);
        shm_table_free(other);
    }
    check_mapping_count(dir, SETS * SHARDS);
    fast = open_file(dir, "fast", SHM_II);
    check_attach_failures(dir);

    pthread_t threads[THREADS];
    int ids[THREADS];
    CHECK(pthread_barrier_init(&workers_ready, NULL, THREADS + 1) == 0);
    CHECK(pthread_barrier_init(&workers_release, NULL, THREADS + 1) == 0);
    for (int i = 0; i < THREADS; i++) {
        ids[i] = i;
        CHECK(pthread_create(&threads[i], NULL, worker, &ids[i]) == 0);
    }
    pthread_barrier_wait(&workers_ready);
    check_mapping_count(dir, SETS * SHARDS);
    CHECK(count_thread_slots(dir) >= (SETS + 1) * THREADS);
    pthread_barrier_wait(&workers_release);
    for (int i = 0; i < THREADS; i++) CHECK(pthread_join(threads[i], NULL) == 0);
    CHECK(pthread_barrier_destroy(&workers_ready) == 0);
    CHECK(pthread_barrier_destroy(&workers_release) == 0);
    CHECK(count_thread_slots(dir) == 0);

    ShmCtx *ctx = shm_ctx_new(0);
    CHECK(ctx && get_int(ctx, fast, integer(1)) == THREADS);
    CHECK(shm_cas_i64(ctx, fast, integer(1), THREADS, 100) == SHM_OK);
    check_policies(ctx, dir);
    check_slot_limit(dir);
    CHECK(shm_writer_registry_overflows() == 0);
    shm_detach(fast);
    shm_ctx_free(ctx);
    for (int i = 0; i < SETS; i++) shm_table_free(tables[i]);
    check_route_lifetime(dir);
    return 0;
}
