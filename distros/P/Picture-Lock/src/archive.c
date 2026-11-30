#include "piclock/archive.h"

#include <string.h>

#include "piclock/piclock.h"
#include "piclock/wipe.h"

/* The stream itself, with no disk in it: the rules of a path and of the
 * order, a writer that will not write what a reader would refuse, and a
 * reader that is fed any bytes at all. */

static const uint8_t magic[PICLOCK_TREE_MAGIC] = { 'P', 'I', 'C', 'T', 'R', 'E', 'E', 1 };

static const uint8_t personal[PICLOCK_BLAKE2B_PERSONAL] = {
    'p', 'i', 'c', 'l', 'o', 'c', 'k', ' ', 'a', 'r', 'c', 'h', 'i', 'v', 'e', 0
};

#define END_TYPE 0x45
#define END_BODY (8 + 8 + PICLOCK_TREE_DIGEST)
#define SIZE_TOP UINT64_C(0x7FFFFFFFFFFFFFFF)

enum { W_FRESH = 0, W_ROOT, W_OPEN, W_ENDED, W_FAILED };
enum { P_FRESH = 0, P_MAGIC, P_HEAD, P_BODY, P_DATA, P_ENDED, P_FAILED };

static void store16(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
}

static void store32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
    p[2] = (uint8_t)(v >> 16);
    p[3] = (uint8_t)(v >> 24);
}

static void store64(uint8_t *p, uint64_t v)
{
    store32(p, (uint32_t)v);
    store32(p + 4, (uint32_t)(v >> 32));
}

static uint32_t load16(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8);
}

static uint32_t load32(const uint8_t *p)
{
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static uint64_t load64(const uint8_t *p)
{
    return (uint64_t)load32(p) | ((uint64_t)load32(p + 4) << 32);
}

/* A signed number out of its two's complement, without leaning on how this
 * machine turns an unsigned number into a signed one. */
static int64_t as_signed(uint64_t v)
{
    return v <= SIZE_TOP ? (int64_t)v : -(int64_t)(~v) - 1;
}

/* A path that is not the root's: relative, components of 1 to 255 bytes
 * with one / between them, none of them . or .. and none holding a zero
 * byte, and no more of them than the format takes. */
static int path_fits(const uint8_t *path, size_t len)
{
    size_t i, start = 0, parts = 0, part;

    if (len < 1 || len > PICLOCK_TREE_PATH_MAX)
        return 0;
    for (i = 0; i <= len; i++) {
        if (i < len && path[i] != '/') {
            if (path[i] == 0)
                return 0;
            continue;
        }
        part = i - start;
        if (part < 1 || part > PICLOCK_TREE_NAME_MAX)
            return 0;
        if (path[start] == '.' && (part == 1 || (part == 2 && path[start + 1] == '.')))
            return 0;
        parts++;
        start = i + 1;
    }
    return parts <= PICLOCK_TREE_DEPTH_MAX;
}

/* Everything about one entry that can be judged without the one before it.
 * The first record is the root, a directory with no path, and no other is. */
static int entry_fits(const piclock_tree_entry *e, int first)
{
    size_t i;

    if (first) {
        if (e->type != PICLOCK_TREE_DIRECTORY || e->path_len != 0)
            return 0;
    } else if (!e->path || !path_fits(e->path, e->path_len)) {
        return 0;
    }
    if (e->nanoseconds > 999999999)
        return 0;
    switch (e->type) {
    case PICLOCK_TREE_FILE:
        if (e->size > SIZE_TOP)
            return 0;
        /* FALLTHROUGH */
    case PICLOCK_TREE_DIRECTORY:
        return e->mode <= 0777;
    case PICLOCK_TREE_LINK:
        if (!e->target || e->target_len < 1 || e->target_len > PICLOCK_TREE_PATH_MAX)
            return 0;
        for (i = 0; i < e->target_len; i++)
            if (e->target[i] == 0)
                return 0;
        return 1;
    default:
        return 0;
    }
}

/* Whether a path may come next after the path of the record before it: its
 * parent is a directory already written, and it is later in tree order.
 *
 * The parent is either the record before it, which must then be a directory
 * (this is its first child), or it is above the record before it. Every
 * path above an accepted record was itself accepted as a directory, so
 * there is nothing more to look up: only the one name to compare, the name
 * under that parent on the way to the record before. */
static int follows(const uint8_t *last, size_t last_len, int last_type,
                   const uint8_t *path, size_t len)
{
    size_t start = len, parent, end, theirs, mine;
    int order;

    while (start > 0 && path[start - 1] != '/')
        start--;
    parent = start ? start - 1 : 0;

    if (parent == last_len && last_type == PICLOCK_TREE_DIRECTORY
        && (parent == 0 || memcmp(path, last, parent) == 0))
        return 1;
    if (parent >= last_len)
        return 0;
    if (parent > 0 && (memcmp(path, last, parent) != 0 || last[parent] != '/'))
        return 0;

    end = start;
    while (end < last_len && last[end] != '/')
        end++;
    theirs = end - start;
    mine   = len - start;
    order  = memcmp(path + start, last + start, theirs < mine ? theirs : mine);
    return order > 0 || (order == 0 && mine > theirs);
}

/* ---- writing --------------------------------------------------------------- */

static int emit(piclock_tree_writer *w, const uint8_t *bytes, size_t len, int hashed)
{
    int code;

    if (!len)
        return PICLOCK_OK;
    if (hashed)
        piclock_blake2b_update(&w->hash, bytes, len);
    code = w->sink(w->ctx, bytes, len);
    if (code != PICLOCK_OK)
        w->stage = W_FAILED;
    return code;
}

static int refuse(piclock_tree_writer *w)
{
    w->stage = W_FAILED;
    return PICLOCK_E_ARGUMENT;
}

int piclock_tree_writer_begin(piclock_tree_writer *w, piclock_tree_sink sink, void *ctx)
{
    if (!w || !sink)
        return PICLOCK_E_ARGUMENT;
    memset(w, 0, sizeof *w);
    w->last = (uint8_t *)piclock_malloc(PICLOCK_TREE_PATH_MAX);
    if (!w->last)
        return PICLOCK_E_MEMORY;
    (void)piclock_blake2b_init(&w->hash, PICLOCK_TREE_DIGEST, NULL, 0, NULL, personal);
    w->sink  = sink;
    w->ctx   = ctx;
    w->stage = W_ROOT;
    return emit(w, magic, sizeof magic, 1);
}

int piclock_tree_writer_entry(piclock_tree_writer *w, const piclock_tree_entry *e)
{
    uint8_t head[7], tail[24];
    size_t tail_len = 0;
    uint32_t body;
    int code;

    if (!w || !e || (w->stage != W_ROOT && w->stage != W_OPEN))
        return PICLOCK_E_ARGUMENT;
    if (w->owed || !entry_fits(e, w->stage == W_ROOT)
        || (w->stage == W_OPEN && !follows(w->last, w->last_len, w->last_type, e->path, e->path_len)))
        return refuse(w);

    if (e->type != PICLOCK_TREE_LINK) {
        store32(tail, e->mode);
        tail_len = 4;
    }
    store64(tail + tail_len, (uint64_t)e->seconds);
    store32(tail + tail_len + 8, e->nanoseconds);
    tail_len += 12;
    if (e->type == PICLOCK_TREE_FILE) {
        store64(tail + tail_len, e->size);
        tail_len += 8;
    }
    body = (uint32_t)(2 + e->path_len + tail_len
                      + (e->type == PICLOCK_TREE_LINK ? 2 + e->target_len : 0));

    head[0] = (uint8_t)e->type;
    store32(head + 1, body);
    store16(head + 5, (uint32_t)e->path_len);
    code = emit(w, head, sizeof head, 1);
    if (code == PICLOCK_OK)
        code = emit(w, e->path, e->path_len, 1);
    if (code == PICLOCK_OK && e->type == PICLOCK_TREE_LINK) {
        store16(head, (uint32_t)e->target_len);
        code = emit(w, head, 2, 1);
        if (code == PICLOCK_OK)
            code = emit(w, e->target, e->target_len, 1);
    }
    if (code == PICLOCK_OK)
        code = emit(w, tail, tail_len, 1);
    if (code != PICLOCK_OK)
        return code;

    if (e->path_len)
        memcpy(w->last, e->path, e->path_len);
    w->last_len  = e->path_len;
    w->last_type = e->type;
    w->records++;
    w->owed  = e->type == PICLOCK_TREE_FILE ? e->size : 0;
    w->stage = W_OPEN;
    return PICLOCK_OK;
}

int piclock_tree_writer_data(piclock_tree_writer *w, const uint8_t *bytes, size_t len)
{
    int code;

    if (!w || w->stage != W_OPEN || (len && !bytes))
        return PICLOCK_E_ARGUMENT;
    if (len > w->owed)
        return refuse(w);
    code = emit(w, bytes, len, 1);
    if (code == PICLOCK_OK) {
        w->owed  -= len;
        w->bytes += len;
    }
    return code;
}

int piclock_tree_writer_end(piclock_tree_writer *w)
{
    uint8_t end[5 + END_BODY];
    int code;

    if (!w || w->stage != W_OPEN)
        return PICLOCK_E_ARGUMENT;
    if (w->owed)
        return refuse(w);
    end[0] = END_TYPE;
    store32(end + 1, END_BODY);
    store64(end + 5, w->records);
    store64(end + 13, w->bytes);
    piclock_blake2b_final(&w->hash, end + 21);
    code = emit(w, end, sizeof end, 0);
    if (code == PICLOCK_OK)
        w->stage = W_ENDED;
    return code;
}

void piclock_tree_writer_free(piclock_tree_writer *w)
{
    if (!w)
        return;
    if (w->last) {
        piclock_wipe(w->last, PICLOCK_TREE_PATH_MAX);
        piclock_free(w->last);
    }
    piclock_wipe(w, sizeof *w);
}

/* ---- reading --------------------------------------------------------------- */

static int broken(piclock_tree_parser *p, int code)
{
    p->stage = P_FAILED;
    return code;
}

int piclock_tree_parser_begin(piclock_tree_parser *p, const piclock_tree_events *events, void *ctx)
{
    if (!p)
        return PICLOCK_E_ARGUMENT;
    memset(p, 0, sizeof *p);
    p->body = (uint8_t *)piclock_malloc(PICLOCK_TREE_BODY_MAX);
    p->last = (uint8_t *)piclock_malloc(PICLOCK_TREE_PATH_MAX);
    if (!p->body || !p->last) {
        piclock_tree_parser_free(p);
        return PICLOCK_E_MEMORY;
    }
    (void)piclock_blake2b_init(&p->hash, PICLOCK_TREE_DIGEST, NULL, 0, NULL, personal);
    p->events = events;
    p->ctx    = ctx;
    p->stage  = P_MAGIC;
    return PICLOCK_OK;
}

/* The five bytes at the head of a record: what kind it is, and whether a
 * body of that length is one that kind can have. Nothing of the body has
 * been taken yet, so a length that is a lie costs nothing. */
static int head_read(piclock_tree_parser *p)
{
    uint32_t least, most;

    p->type     = p->head[0];
    p->body_len = load32(p->head + 1);
    switch (p->type) {
    case PICLOCK_TREE_DIRECTORY: least = 2 + 16; most = least + PICLOCK_TREE_PATH_MAX; break;
    case PICLOCK_TREE_FILE:      least = 2 + 24; most = least + PICLOCK_TREE_PATH_MAX; break;
    case PICLOCK_TREE_LINK:      least = 2 + 1 + 2 + 1 + 12; most = PICLOCK_TREE_BODY_MAX; break;
    case END_TYPE:               least = most = END_BODY; break;
    default:
        return PICLOCK_E_ARCHIVE;
    }
    if (p->body_len < least || p->body_len > most)
        return PICLOCK_E_ARCHIVE;
    /* The end comes after the root at the least, and is in no digest. */
    if (p->type == END_TYPE)
        return p->records ? PICLOCK_OK : PICLOCK_E_ARCHIVE;
    piclock_blake2b_update(&p->hash, p->head, 5);
    return PICLOCK_OK;
}

static int end_read(piclock_tree_parser *p)
{
    uint8_t digest[PICLOCK_TREE_DIGEST];
    int same;

    piclock_blake2b_final(&p->hash, digest);
    same = load64(p->body) == p->records && load64(p->body + 8) == p->bytes
        && memcmp(digest, p->body + 16, sizeof digest) == 0;
    piclock_wipe(digest, sizeof digest);
    if (!same)
        return PICLOCK_E_ARCHIVE;
    p->stage = P_ENDED;
    return PICLOCK_OK;
}

/* A whole body is in hand. It is taken apart, checked against every rule,
 * and only then told to whoever is listening. */
static int body_read(piclock_tree_parser *p)
{
    piclock_tree_entry e;
    const uint8_t *b = p->body;
    size_t n = p->body_len, at;
    int code = PICLOCK_OK;

    if (p->type == END_TYPE)
        return end_read(p);
    piclock_blake2b_update(&p->hash, b, n);

    memset(&e, 0, sizeof e);
    e.type     = p->type;
    e.path_len = load16(b);
    e.path     = b + 2;
    at         = 2 + e.path_len;
    if (p->type == PICLOCK_TREE_LINK) {
        if (n < at + 2)
            return PICLOCK_E_ARCHIVE;
        e.target_len = load16(b + at);
        e.target     = b + at + 2;
        at += 2 + e.target_len;
        if (n != at + 12)
            return PICLOCK_E_ARCHIVE;
    } else {
        if (n != at + 16 + (p->type == PICLOCK_TREE_FILE ? 8 : 0))
            return PICLOCK_E_ARCHIVE;
        e.mode = load32(b + at);
        at += 4;
    }
    e.seconds     = as_signed(load64(b + at));
    e.nanoseconds = load32(b + at + 8);
    if (p->type == PICLOCK_TREE_FILE)
        e.size = load64(b + at + 12);

    if (!entry_fits(&e, p->records == 0)
        || (p->records && !follows(p->last, p->last_len, p->last_type, e.path, e.path_len)))
        return PICLOCK_E_ARCHIVE;

    /* A target is handed out ended with a zero byte. The byte after it was
     * the first of the time, which has been read. */
    if (p->type == PICLOCK_TREE_LINK)
        p->body[2 + e.path_len + 2 + e.target_len] = 0;

    if (p->events && p->events->entry)
        code = p->events->entry(p->ctx, &e);
    if (code != PICLOCK_OK)
        return code;

    if (e.path_len)
        memcpy(p->last, e.path, e.path_len);
    p->last_len  = e.path_len;
    p->last_type = e.type;
    p->records++;
    p->owed = e.type == PICLOCK_TREE_FILE ? e.size : 0;
    if (e.type == PICLOCK_TREE_FILE && !p->owed && p->events && p->events->file_done)
        code = p->events->file_done(p->ctx);
    p->stage = p->owed ? P_DATA : P_HEAD;
    return code;
}

int piclock_tree_parser_feed(piclock_tree_parser *p, const uint8_t *bytes, size_t len)
{
    size_t want, take;
    int code;

    if (!p || (len && !bytes) || p->stage == P_FRESH)
        return PICLOCK_E_ARGUMENT;
    while (len) {
        code = PICLOCK_OK;
        switch (p->stage) {
        case P_MAGIC:
        case P_HEAD:
            want = p->stage == P_MAGIC ? sizeof magic : 5;
            take = want - p->have < len ? want - p->have : len;
            memcpy(p->head + p->have, bytes, take);
            p->have += take;
            bytes += take;
            len -= take;
            if (p->have < want)
                break;
            p->have = 0;
            if (p->stage == P_MAGIC) {
                if (memcmp(p->head, magic, sizeof magic) != 0)
                    return broken(p, PICLOCK_E_ARCHIVE);
                piclock_blake2b_update(&p->hash, p->head, sizeof magic);
                p->stage = P_HEAD;
            } else {
                code = head_read(p);
                p->stage = P_BODY;
            }
            break;

        case P_BODY:
            take = p->body_len - p->have < len ? p->body_len - p->have : len;
            memcpy(p->body + p->have, bytes, take);
            p->have += take;
            bytes += take;
            len -= take;
            if (p->have < p->body_len)
                break;
            p->have = 0;
            code = body_read(p);
            break;

        case P_DATA:
            take = p->owed < len ? (size_t)p->owed : len;
            piclock_blake2b_update(&p->hash, bytes, take);
            if (p->events && p->events->data)
                code = p->events->data(p->ctx, bytes, take);
            bytes += take;
            len -= take;
            p->owed  -= take;
            p->bytes += take;
            if (code == PICLOCK_OK && !p->owed) {
                p->stage = P_HEAD;
                if (p->events && p->events->file_done)
                    code = p->events->file_done(p->ctx);
            }
            break;

        default:
            /* A byte after the end, or anything at all after a refusal. */
            return broken(p, PICLOCK_E_ARCHIVE);
        }
        if (code != PICLOCK_OK)
            return broken(p, code);
    }
    return PICLOCK_OK;
}

int piclock_tree_parser_end(piclock_tree_parser *p, uint64_t *records, uint64_t *bytes)
{
    if (!p || p->stage == P_FRESH)
        return PICLOCK_E_ARGUMENT;
    if (p->stage != P_ENDED)
        return broken(p, PICLOCK_E_ARCHIVE);
    if (records)
        *records = p->records;
    if (bytes)
        *bytes = p->bytes;
    return PICLOCK_OK;
}

void piclock_tree_parser_free(piclock_tree_parser *p)
{
    if (!p)
        return;
    if (p->body) {
        piclock_wipe(p->body, PICLOCK_TREE_BODY_MAX);
        piclock_free(p->body);
    }
    if (p->last) {
        piclock_wipe(p->last, PICLOCK_TREE_PATH_MAX);
        piclock_free(p->last);
    }
    piclock_wipe(p, sizeof *p);
}
