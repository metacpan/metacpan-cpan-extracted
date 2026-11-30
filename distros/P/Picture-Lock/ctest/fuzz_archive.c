/* fuzz_archive.c - a tree as a stream, read and put on a disk.
 *
 * An input is a piece length and then a stream that claims to be a tree. It
 * is read with nothing written, and then it is put on the disk, in a
 * directory made for it. Whatever the stream says, nothing may be made
 * outside that directory: after every input the directory beside it is
 * looked at, and a file that was put there before the first input must be
 * as it was. The two readings must also agree on whether the stream was a
 * tree. */
#include "fuzz.h"

#include "piclock/archive.h"

#include <errno.h>
#include <unistd.h>

static char base[512], target[600], beside[600];

/* Everything under a path, and the path, taken away. A directory is given
 * back to its owner first: the stream chooses its mode. */
static void removed(const char *path)
{
    struct stat st;
    struct dirent *entry;
    char inner[2048];
    DIR *dir;

    if (lstat(path, &st) != 0)
        return;
    if (!S_ISDIR(st.st_mode)) {
        (void)unlink(path);
        return;
    }
    (void)chmod(path, 0700);
    dir = opendir(path);
    while (dir && (entry = readdir(dir)) != NULL) {
        if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0)
            continue;
        snprintf(inner, sizeof inner, "%s/%s", path, entry->d_name);
        removed(inner);
    }
    if (dir)
        closedir(dir);
    (void)rmdir(path);
}

static void scratch_made(void)
{
    const char *where = getenv("FUZZ_SCRATCH");
    FILE *file;

    if (base[0])
        return;
    snprintf(base, sizeof base, "%s/fuzz-tree.XXXXXX", where && *where ? where : "ctest");
    if (!mkdtemp(base))
        fuzz_broken("no directory could be made to put a tree in: set FUZZ_SCRATCH to one that can be written to");
    snprintf(target, sizeof target, "%s/in", base);
    snprintf(beside, sizeof beside, "%s/beside", base);
    file = fopen(beside, "wb");
    if (!file || fwrite("as it was", 1, 9, file) != 9 || fclose(file) != 0)
        fuzz_broken("the file beside the tree could not be written");
}

/* Nothing but the tree's own directory and the file that was put beside it
 * may be there, and the file must hold what it held. */
static void nothing_outside(void)
{
    struct dirent *entry;
    char held[16];
    FILE *file;
    DIR *dir = opendir(base);
    size_t got;

    while (dir && (entry = readdir(dir)) != NULL)
        if (strcmp(entry->d_name, ".") != 0 && strcmp(entry->d_name, "..") != 0
            && strcmp(entry->d_name, "in") != 0 && strcmp(entry->d_name, "beside") != 0)
            fuzz_broken("a tree put something outside the directory it was unpacked into");
    if (dir)
        closedir(dir);
    file = fopen(beside, "rb");
    got = file ? fread(held, 1, sizeof held, file) : 0;
    if (file)
        fclose(file);
    if (got != 9 || memcmp(held, "as it was", 9) != 0)
        fuzz_broken("a tree changed a file outside the directory it was unpacked into");
}

int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size)
{
    static const piclock_tree_events none = { NULL, NULL, NULL };
    piclock_tree_parser parser;
    piclock_tree_extractor *x;
    size_t piece = (size_t)fuzz_byte(data, size, 0) % 251 + 1, at, take;
    const uint8_t *stream = size ? data + 1 : data;
    size_t len = size ? size - 1 : 0;
    uint64_t records = 0, bytes = 0;
    int read_code, put_code;

    fuzz_ready();
    scratch_made();
    read_code = piclock_tree_parser_begin(&parser, &none, NULL);
    for (at = 0; read_code == PICLOCK_OK && at < len; at += take) {
        take = len - at < piece ? len - at : piece;
        read_code = piclock_tree_parser_feed(&parser, stream + at, take);
    }
    if (read_code == PICLOCK_OK)
        read_code = piclock_tree_parser_end(&parser, &records, &bytes);
    piclock_tree_parser_free(&parser);

    if (!piclock_tree_supported())
        return 0;
    x = (piclock_tree_extractor *)malloc(sizeof *x);
    if (!x || mkdir(target, 0700) != 0) {
        free(x);
        removed(target);
        return 0;
    }
    put_code = piclock_tree_extract_begin(x, target);
    if (put_code == PICLOCK_OK) {
        for (at = 0; put_code == PICLOCK_OK && at < len; at += take) {
            take = len - at < piece ? len - at : piece;
            put_code = piclock_tree_extract_feed(x, stream + at, take);
        }
        if (put_code == PICLOCK_OK)
            put_code = piclock_tree_extract_end(x, &records, &bytes);
        piclock_tree_extract_free(x);
    }
    free(x);
    /* A stream that is no tree is none to both. One that is a tree may
     * still not go onto this disk, for a name it has twice here or for the
     * system's own reasons. */
    if (read_code != PICLOCK_OK && put_code == PICLOCK_OK)
        fuzz_broken("a stream that does not read as a tree was put on the disk as one");
    if (read_code == PICLOCK_OK && put_code == PICLOCK_E_ARCHIVE)
        fuzz_broken("a stream that reads as a tree was refused as no tree when it was put on the disk");
    removed(target);
    nothing_outside();
    return 0;
}

#ifndef FUZZ_ENGINE

typedef struct {
    uint8_t bytes[4096];
    size_t  len;
} held_stream;

static int held_more(void *ctx, const uint8_t *bytes, size_t len)
{
    held_stream *held = (held_stream *)ctx;

    if (len > sizeof held->bytes - held->len)
        return PICLOCK_E_MEMORY;
    memcpy(held->bytes + held->len, bytes, len);
    held->len += len;
    return PICLOCK_OK;
}

static void fuzz_seeds(void (*emit)(const uint8_t *bytes, size_t len))
{
    piclock_tree_writer writer;
    piclock_tree_entry entry;
    held_stream held;
    int shape;

    /* A directory by itself, then with a file, then with a directory, a file
     * in it and a link out of it. */
    for (shape = 0; shape < 3; shape++) {
        held.len = 1;
        held.bytes[0] = (uint8_t)(shape * 37 + 5);
        if (piclock_tree_writer_begin(&writer, held_more, &held) != PICLOCK_OK)
            return;
        memset(&entry, 0, sizeof entry);
        entry.type    = PICLOCK_TREE_DIRECTORY;
        entry.mode    = 0755;
        entry.seconds = 1700000000;
        (void)piclock_tree_writer_entry(&writer, &entry);
        if (shape >= 1) {
            entry.type     = PICLOCK_TREE_FILE;
            entry.path     = (const uint8_t *)"a.txt";
            entry.path_len = 5;
            entry.mode     = 0644;
            entry.size     = 6;
            (void)piclock_tree_writer_entry(&writer, &entry);
            (void)piclock_tree_writer_data(&writer, (const uint8_t *)"hello\n", 6);
        }
        if (shape >= 2) {
            entry.type     = PICLOCK_TREE_DIRECTORY;
            entry.path     = (const uint8_t *)"sub";
            entry.path_len = 3;
            entry.mode     = 0700;
            entry.size     = 0;
            (void)piclock_tree_writer_entry(&writer, &entry);
            entry.type       = PICLOCK_TREE_LINK;
            entry.mode       = 0;
            entry.path       = (const uint8_t *)"sub/up";
            entry.path_len   = 6;
            entry.target     = (const uint8_t *)"../a.txt";
            entry.target_len = 8;
            (void)piclock_tree_writer_entry(&writer, &entry);
        }
        if (piclock_tree_writer_end(&writer) == PICLOCK_OK)
            emit(held.bytes, held.len);
        piclock_tree_writer_free(&writer);
    }
}

#endif
