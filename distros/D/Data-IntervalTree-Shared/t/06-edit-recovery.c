#include "intervaltree.h"
#include <sys/wait.h>

#define CHECK(test) do { if (!(test)) { fprintf(stderr, "line %d: %s\n", __LINE__, #test); exit(1); } } while (0)

typedef struct {
    const char *name;
    uint32_t edit;
    uint64_t id;
    enum ItTestEditPhase phase;
    unsigned occurrence;
} EditCase;

static const EditCase cases[] = {
    {"remove-published", IT_EDIT_REMOVE, 7, IT_TEST_EDIT_PUBLISHED, 1},
    {"move-published", IT_EDIT_REMOVE, 7, IT_TEST_MOVE_PUBLISHED, 1},
    {"tail-published", IT_EDIT_REMOVE, 10, IT_TEST_MOVE_PUBLISHED, 1},
    {"move-copied", IT_EDIT_REMOVE, 7, IT_TEST_MOVE_COPIED, 1},
    {"move-counted", IT_EDIT_REMOVE, 7, IT_TEST_MOVE_COUNTED, 1},
    {"move-cleared", IT_EDIT_REMOVE, 7, IT_TEST_MOVE_CLEARED, 1},
    {"second-move", IT_EDIT_REMOVE, 7, IT_TEST_MOVE_PUBLISHED, 2},
    {"update-published", IT_EDIT_UPDATE, 7, IT_TEST_EDIT_PUBLISHED, 1},
    {"update-written", IT_EDIT_UPDATE, 7, IT_TEST_UPDATE_WRITTEN, 1},
    {"clear-counted", IT_EDIT_CLEAR, 0, IT_TEST_CLEAR_COUNTED, 1},
};
static const EditCase *selected;
static unsigned remaining;

static void it_test_edit(ItHeader *hdr, enum ItTestEditPhase phase) {
    if (!selected || phase != selected->phase || --remaining != 0) return;
    if (phase == IT_TEST_EDIT_PUBLISHED) CHECK(hdr->dirty == 0);
    if (phase == IT_TEST_MOVE_PUBLISHED) {
        CHECK(hdr->move_count > 0);
        CHECK((hdr->move_to == hdr->move_count - 1) == (selected->id == 10));
    }
    if (phase == IT_TEST_MOVE_CLEARED) CHECK(hdr->move_count == 0);
    if (phase == IT_TEST_CLEAR_COUNTED) CHECK(hdr->count == 0 && hdr->root != IT_NIL);
    raise(SIGSTOP);
}

int main(int argc, char **argv) {
    CHECK(argc == 3);
    const char *path = argv[1];
    const EditCase *scenario = NULL;
    for (size_t i = 0; i < sizeof(cases) / sizeof(*cases); i++)
        if (strcmp(cases[i].name, argv[2]) == 0) scenario = &cases[i];
    CHECK(scenario);
    char err[IT_ERR_BUFLEN];
    ItHandle *h = it_create(path, 7, 0600, 0, err);
    CHECK(h);
    const uint64_t ids[] = {7, 9, 7, 8, 7, 10};
    const size_t n = sizeof(ids) / sizeof(*ids);
    it_rwlock_wrlock(h);
    for (size_t i = 0; i < n; i++)
        CHECK(it_add_locked(h, i, i + 1, ids[i]) == (int64_t)i);
    it_build_locked(h);
    it_rwlock_wrunlock(h);
    it_destroy(h);

    pid_t child = fork();
    CHECK(child >= 0);
    if (!child) {
        selected = scenario;
        remaining = selected->occurrence;
        h = it_create(path, 7, 0600, 0, err);
        CHECK(h);
        it_rwlock_wrlock(h);
        if (selected->edit == IT_EDIT_CLEAR) it_clear_locked(h);
        else CHECK(it_edit_id_locked(h, selected->id, selected->edit, 20, 21));
        _exit(1);
    }
    int status;
    CHECK(waitpid(child, &status, WUNTRACED) == child && WIFSTOPPED(status) && WSTOPSIG(status) == SIGSTOP);
    CHECK(kill(child, SIGKILL) == 0);
    CHECK(waitpid(child, &status, 0) == child && WIFSIGNALED(status) && WTERMSIG(status) == SIGKILL);
    return 0;
}
