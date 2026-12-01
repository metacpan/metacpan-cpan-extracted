/* What the system's headers declare depends on which Windows they are told
 * to expect, and they are told by the first of them that is read. Some of
 * the calls below came with Windows Vista. A compiler whose headers expect
 * an earlier one leaves them out, so it is told here, before any header. */
#if defined(_WIN32)
#if !defined(_WIN32_WINNT) || _WIN32_WINNT < 0x0600
#undef _WIN32_WINNT
#define _WIN32_WINNT 0x0600
#endif
#if defined(WINVER) && WINVER < 0x0600
#undef WINVER
#define WINVER 0x0600
#endif
#endif

#include "piclock/config.h"
#include "piclock/windows.h"

/* The calls of a POSIX system that the engine makes, as Windows has them.
 * windows.h says what is promised and what cannot be. */

/* 1 where this file is what the engine's disk calls go to. */
int piclock_windows_here(void)
{
#if defined(_WIN32)
    return 1;
#else
    return 0;
#endif
}

#if defined(_WIN32)

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#include <winioctl.h>

#include <stdarg.h>
#include <wchar.h>

#include "piclock/piclock.h"

#ifndef SYMBOLIC_LINK_FLAG_DIRECTORY
#define SYMBOLIC_LINK_FLAG_DIRECTORY 0x1
#endif
#ifndef SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE
#define SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE 0x2
#endif
#ifndef IO_REPARSE_TAG_SYMLINK
#define IO_REPARSE_TAG_SYMLINK 0xA000000CUL
#endif
#ifndef IO_REPARSE_TAG_MOUNT_POINT
#define IO_REPARSE_TAG_MOUNT_POINT 0xA0000003UL
#endif
#ifndef MAXIMUM_REPARSE_DATA_BUFFER_SIZE
#define MAXIMUM_REPARSE_DATA_BUFFER_SIZE (16 * 1024)
#endif

/* Seconds from the first day of 1601, where the system's clock begins, to
 * the first day of 1970, where everyone else's does. */
#define EPOCH_APART INT64_C(11644473600)

#define ALL_MAY (FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)

/* ---- what the system said, as errno has it ----------------------------------- */

static int errno_of(DWORD said)
{
    switch (said) {
    case ERROR_FILE_NOT_FOUND:
    case ERROR_PATH_NOT_FOUND:
    case ERROR_INVALID_DRIVE:
    case ERROR_BAD_NETPATH:
    case ERROR_BAD_NET_NAME:
        return ENOENT;
    case ERROR_ACCESS_DENIED:
    case ERROR_LOCK_VIOLATION:
    case ERROR_CANT_ACCESS_FILE:
        return EACCES;
    case ERROR_SHARING_VIOLATION:
        return EBUSY;
    case ERROR_WRITE_PROTECT:
        return EROFS;
    case ERROR_FILE_EXISTS:
    case ERROR_ALREADY_EXISTS:
        return EEXIST;
    case ERROR_DIR_NOT_EMPTY:
        return ENOTEMPTY;
    case ERROR_NOT_ENOUGH_MEMORY:
    case ERROR_OUTOFMEMORY:
        return ENOMEM;
    case ERROR_DISK_FULL:
    case ERROR_HANDLE_DISK_FULL:
        return ENOSPC;
    case ERROR_INVALID_HANDLE:
        return EBADF;
    case ERROR_PRIVILEGE_NOT_HELD:
        return EPERM;
    case ERROR_NOT_SUPPORTED:
    case ERROR_INVALID_FUNCTION:
        return ENOSYS;
    case ERROR_FILENAME_EXCED_RANGE:
        return ENAMETOOLONG;
    case ERROR_INVALID_NAME:
    case ERROR_INVALID_PARAMETER:
    case ERROR_BAD_PATHNAME:
        return EINVAL;
    case ERROR_DIRECTORY:
        return ENOTDIR;
    case ERROR_NOT_SAME_DEVICE:
        return EXDEV;
    case ERROR_NO_UNICODE_TRANSLATION:
        return EILSEQ;
    case ERROR_TOO_MANY_OPEN_FILES:
        return EMFILE;
    case ERROR_CANT_RESOLVE_FILENAME:
        return ELOOP;
    default:
        return EIO;
    }
}

static int failed_as(DWORD said)
{
    errno = errno_of(said);
    return -1;
}

/* ---- descriptors --------------------------------------------------------------- */

typedef struct {
    volatile LONG taken;
    HANDLE        handle;
    int           is_dir;
    wchar_t      *path;     /* a directory's own, for the names inside it */
} slot;

#define SLOTS    512
#define FIRST_FD 3

static slot slots[SLOTS];

static int slot_taken(void)
{
    int i;

    for (i = 0; i < SLOTS; i++)
        if (InterlockedCompareExchange(&slots[i].taken, 1, 0) == 0) {
            slots[i].handle = INVALID_HANDLE_VALUE;
            slots[i].is_dir = 0;
            slots[i].path   = NULL;
            return i;
        }
    errno = EMFILE;
    return -1;
}

static void slot_given_back(int i)
{
    if (slots[i].path)
        piclock_free(slots[i].path);
    slots[i].path   = NULL;
    slots[i].handle = INVALID_HANDLE_VALUE;
    InterlockedExchange(&slots[i].taken, 0);
}

static slot *slot_of(int fd)
{
    if (fd < FIRST_FD || fd >= FIRST_FD + SLOTS || !slots[fd - FIRST_FD].taken) {
        errno = EBADF;
        return NULL;
    }
    return slots + (fd - FIRST_FD);
}

/* The same, for a call that needs the handle: a directory that was removed
 * while it was open has none. */
static slot *slot_held(int fd)
{
    slot *s = slot_of(fd);

    if (s && s->handle == INVALID_HANDLE_VALUE) {
        errno = EBADF;
        return NULL;
    }
    return s;
}

int piclock_w_open_count(void)
{
    int i, count = 0;

    for (i = 0; i < SLOTS; i++)
        count += slots[i].taken ? 1 : 0;
    return count;
}

/* ---- names ----------------------------------------------------------------------- */

/* Text as the system has it, with room after it for more. Strictly, what is
 * not UTF-8 is refused. Leniently it is then read in the system's own code
 * page, which is what a path typed at a prompt is in. */
static wchar_t *widened(const char *text, size_t len, int lenient, size_t more, size_t *units)
{
    wchar_t *wide;
    UINT page = CP_UTF8;
    DWORD flags = MB_ERR_INVALID_CHARS;
    int need = 0;

    *units = 0;
    if (len > 32767 * 3) {
        errno = ENAMETOOLONG;
        return NULL;
    }
    if (len) {
        need = MultiByteToWideChar(page, flags, text, (int)len, NULL, 0);
        if (need <= 0 && lenient) {
            page  = CP_ACP;
            flags = 0;
            need  = MultiByteToWideChar(page, flags, text, (int)len, NULL, 0);
        }
        if (need <= 0) {
            errno = EILSEQ;
            return NULL;
        }
    }
    wide = (wchar_t *)piclock_malloc(((size_t)need + more + 1) * sizeof *wide);
    if (!wide) {
        errno = ENOMEM;
        return NULL;
    }
    if (need && MultiByteToWideChar(page, flags, text, (int)len, wide, need) != need) {
        piclock_free(wide);
        errno = EILSEQ;
        return NULL;
    }
    wide[need] = 0;
    *units = (size_t)need;
    return wide;
}

/* A path as the caller gave it, as every call here hands one to the system:
 * UTF-16, whole from the root of its drive or its share, and behind the
 * prefix that lifts the limit of 260 and has the system take it as it is. */
static wchar_t *path_given(const char *path)
{
    wchar_t *wide, *whole, *made;
    size_t units, i;
    DWORD need, got;

    if (!path || !path[0]) {
        errno = ENOENT;
        return NULL;
    }
    wide = widened(path, strlen(path), 1, 0, &units);
    if (!wide)
        return NULL;
    for (i = 0; i < units; i++)
        if (wide[i] == L'/')
            wide[i] = L'\\';
    if (units >= 4 && wide[0] == L'\\' && wide[1] == L'\\' && (wide[2] == L'?' || wide[2] == L'.') && wide[3] == L'\\')
        return wide;
    need = GetFullPathNameW(wide, 0, NULL, NULL);
    if (!need) {
        got = GetLastError();
        piclock_free(wide);
        errno = errno_of(got);
        return NULL;
    }
    whole = (wchar_t *)piclock_malloc(((size_t)need + 1) * sizeof *whole);
    if (!whole) {
        piclock_free(wide);
        errno = ENOMEM;
        return NULL;
    }
    got = GetFullPathNameW(wide, need + 1, whole, NULL);
    piclock_free(wide);
    if (!got || got > need) {
        piclock_free(whole);
        errno = EINVAL;
        return NULL;
    }
    /* The name of a device comes back behind a prefix of the system's own,
     * and is handed on as it is. */
    if (got >= 4 && whole[0] == L'\\' && whole[1] == L'\\' && (whole[2] == L'?' || whole[2] == L'.') && whole[3] == L'\\')
        return whole;
    /* A name the caller ended with a backslash is the same name without it,
     * but for the root of a drive, which is nothing else. */
    while (got > 3 && whole[got - 1] == L'\\')
        whole[--got] = 0;
    made = (wchar_t *)piclock_malloc(((size_t)got + 8 + 1) * sizeof *made);
    if (!made) {
        piclock_free(whole);
        errno = ENOMEM;
        return NULL;
    }
    if (got >= 2 && whole[0] == L'\\' && whole[1] == L'\\') {
        memcpy(made, L"\\\\?\\UNC\\", 8 * sizeof *made);
        memcpy(made + 8, whole + 2, ((size_t)got - 2 + 1) * sizeof *made);
    } else {
        memcpy(made, L"\\\\?\\", 4 * sizeof *made);
        memcpy(made + 4, whole, ((size_t)got + 1) * sizeof *made);
    }
    piclock_free(whole);
    return made;
}

/* A name inside an open directory: the directory's own path, a backslash
 * and the name. The name is one component, and one that holds what would
 * make it more than that, or name another thing, is refused here whoever
 * let it through. */
static wchar_t *path_inside(int parent, const char *name)
{
    slot *s;
    wchar_t *wide, *made;
    size_t parent_len, units, i;

    if (parent == PICLOCK_W_FDCWD)
        return path_given(name);
    s = slot_of(parent);
    if (!s)
        return NULL;
    if (!s->is_dir || !s->path) {
        errno = ENOTDIR;
        return NULL;
    }
    if (!name || !name[0] || !strcmp(name, ".") || !strcmp(name, "..")) {
        errno = EINVAL;
        return NULL;
    }
    for (i = 0; name[i]; i++)
        if (name[i] == '/' || name[i] == '\\' || name[i] == ':') {
            errno = EINVAL;
            return NULL;
        }
    wide = widened(name, i, 0, 0, &units);
    if (!wide)
        return NULL;
    parent_len = wcslen(s->path);
    made = (wchar_t *)piclock_malloc((parent_len + 1 + units + 1) * sizeof *made);
    if (!made) {
        piclock_free(wide);
        errno = ENOMEM;
        return NULL;
    }
    memcpy(made, s->path, parent_len * sizeof *made);
    if (parent_len && made[parent_len - 1] != L'\\')
        made[parent_len++] = L'\\';
    memcpy(made + parent_len, wide, (units + 1) * sizeof *made);
    piclock_free(wide);
    return made;
}

/* ---- what a thing is ------------------------------------------------------------- */

/* Whether a thing that stands in for another is a link as the engine means
 * one, a symbolic link or a junction, and not a file that some other
 * program keeps elsewhere and fetches when it is read. What cannot be asked
 * is taken for a link, which is the careful answer. */
static int names_another(HANDLE handle, DWORD attributes)
{
    FILE_ATTRIBUTE_TAG_INFO tag;

    if (!(attributes & FILE_ATTRIBUTE_REPARSE_POINT))
        return 0;
    if (!GetFileInformationByHandleEx(handle, FileAttributeTagInfo, &tag, sizeof tag))
        return 1;
    return (tag.ReparseTag & 0x20000000UL) != 0;
}

static void filled(struct piclock_w_stat *st, const BY_HANDLE_FILE_INFORMATION *info, int link)
{
    uint64_t ticks = ((uint64_t)info->ftLastWriteTime.dwHighDateTime << 32) | info->ftLastWriteTime.dwLowDateTime;

    memset(st, 0, sizeof *st);
    if (link)
        st->st_mode = PICLOCK_W_IFLNK | 0777;
    else if (info->dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY)
        st->st_mode = PICLOCK_W_IFDIR | 0755;
    else
        st->st_mode = PICLOCK_W_IFREG | ((info->dwFileAttributes & FILE_ATTRIBUTE_READONLY) ? 0444 : 0644);
    st->st_nlink     = info->nNumberOfLinks;
    st->st_dev       = info->dwVolumeSerialNumber;
    st->st_ino       = ((uint64_t)info->nFileIndexHigh << 32) | info->nFileIndexLow;
    st->st_size      = (int64_t)(((uint64_t)info->nFileSizeHigh << 32) | info->nFileSizeLow);
    st->st_mtime     = (int64_t)(ticks / 10000000) - EPOCH_APART;
    st->st_mtimensec = (long)(ticks % 10000000) * 100;
}

/* What a path names, with no link followed. wide is taken. */
static int looked_at(wchar_t *wide, struct piclock_w_stat *st)
{
    BY_HANDLE_FILE_INFORMATION info;
    HANDLE handle;
    DWORD said = 0;
    int link = 0, tried, fine = 0;

    if (!wide)
        return -1;
    /* The second look is for what stands in for itself: it is asked what it
     * is as any program would ask. */
    for (tried = 0; tried < 2 && !fine; tried++) {
        handle = CreateFileW(wide, FILE_READ_ATTRIBUTES, ALL_MAY, NULL, OPEN_EXISTING,
                             FILE_FLAG_BACKUP_SEMANTICS | (tried ? 0 : FILE_FLAG_OPEN_REPARSE_POINT), NULL);
        if (handle == INVALID_HANDLE_VALUE) {
            said = GetLastError();
            break;
        }
        if (!GetFileInformationByHandle(handle, &info)) {
            said = GetLastError();
            CloseHandle(handle);
            break;
        }
        link = tried ? 0 : names_another(handle, info.dwFileAttributes);
        fine = tried || link || !(info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT);
        CloseHandle(handle);
    }
    piclock_free(wide);
    if (!fine)
        return failed_as(said);
    filled(st, &info, link);
    return 0;
}

/* ---- opening --------------------------------------------------------------------- */

/* Opens what a path names and gives it a descriptor. wide is taken.
 *
 * A directory that is asked for as one is opened so that nobody can rename
 * or remove it while it is open: that is what stands here for a handle that
 * names are opened inside. It is opened with the right to set its time,
 * and where that is not allowed, without. */
static int opened(wchar_t *wide, int flags)
{
    static const DWORD more_for_directory[2] = { FILE_WRITE_ATTRIBUTES, 0 };
    BY_HANDLE_FILE_INFORMATION info;
    HANDLE handle = INVALID_HANDLE_VALUE;
    DWORD access = 0, share, how, behind, said = 0;
    int mode = flags & 3, as_dir = (flags & PICLOCK_W_O_DIRECTORY) != 0, pass, passes, index, is_dir;

    if (!wide)
        return -1;
    how    = (flags & PICLOCK_W_O_CREAT) ? ((flags & PICLOCK_W_O_EXCL) ? CREATE_NEW : OPEN_ALWAYS) : OPEN_EXISTING;
    share  = as_dir ? (FILE_SHARE_READ | FILE_SHARE_WRITE) : ALL_MAY;
    behind = FILE_FLAG_BACKUP_SEMANTICS | ((flags & PICLOCK_W_O_NOFOLLOW) ? FILE_FLAG_OPEN_REPARSE_POINT : 0);
    passes = as_dir && mode == PICLOCK_W_O_RDONLY ? 2 : 1;
    for (pass = 0; pass < passes; pass++) {
        if (mode == PICLOCK_W_O_RDONLY)
            access = GENERIC_READ | (as_dir ? more_for_directory[pass] : 0);
        else if (mode == PICLOCK_W_O_WRONLY)
            access = GENERIC_WRITE | FILE_READ_ATTRIBUTES;
        else
            access = GENERIC_READ | GENERIC_WRITE;
        handle = CreateFileW(wide, access, share, NULL, how, behind | FILE_ATTRIBUTE_NORMAL, NULL);
        if (handle != INVALID_HANDLE_VALUE)
            break;
        said = GetLastError();
        if (said != ERROR_ACCESS_DENIED)
            break;
    }
    if (handle == INVALID_HANDLE_VALUE) {
        /* A name that is taken by a directory may be refused in other words
         * than a name that is taken: it is taken all the same. */
        if ((flags & PICLOCK_W_O_CREAT) && said == ERROR_ACCESS_DENIED && GetFileAttributesW(wide) != INVALID_FILE_ATTRIBUTES)
            said = ERROR_FILE_EXISTS;
        piclock_free(wide);
        return failed_as(said);
    }
    if (!GetFileInformationByHandle(handle, &info)) {
        said = GetLastError();
        CloseHandle(handle);
        piclock_free(wide);
        return failed_as(said);
    }
    if ((flags & PICLOCK_W_O_NOFOLLOW) && (info.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
        if (names_another(handle, info.dwFileAttributes)) {
            CloseHandle(handle);
            piclock_free(wide);
            errno = ELOOP;
            return -1;
        }
        /* It stands in for itself: it is opened again as any program would
         * open it. */
        CloseHandle(handle);
        handle = CreateFileW(wide, access, share, NULL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, NULL);
        if (handle == INVALID_HANDLE_VALUE || !GetFileInformationByHandle(handle, &info)) {
            said = GetLastError();
            if (handle != INVALID_HANDLE_VALUE)
                CloseHandle(handle);
            piclock_free(wide);
            return failed_as(said);
        }
    }
    is_dir = (info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
    if ((as_dir && !is_dir) || (is_dir && mode != PICLOCK_W_O_RDONLY)) {
        CloseHandle(handle);
        piclock_free(wide);
        errno = as_dir ? ENOTDIR : EISDIR;
        return -1;
    }
    index = slot_taken();
    if (index < 0) {
        CloseHandle(handle);
        piclock_free(wide);
        return -1;
    }
    slots[index].handle = handle;
    slots[index].is_dir = is_dir;
    if (is_dir)
        slots[index].path = wide;
    else
        piclock_free(wide);
    return index + FIRST_FD;
}

int piclock_w_open(const char *path, int flags, ...)
{
    return opened(path_given(path), flags);
}

int piclock_w_openat(int parent, const char *name, int flags, ...)
{
    return opened(path_inside(parent, name), flags);
}

/* A descriptor whose directory was removed while it was open has no handle
 * left to close, and is closed all the same. */
int piclock_w_close(int fd)
{
    slot *s = slot_of(fd);
    DWORD said = 0;
    BOOL closed = TRUE;

    if (!s)
        return -1;
    if (s->handle != INVALID_HANDLE_VALUE) {
        closed = CloseHandle(s->handle);
        if (!closed)
            said = GetLastError();
    }
    slot_given_back(fd - FIRST_FD);
    return closed ? 0 : failed_as(said);
}

/* ---- reading and writing ----------------------------------------------------------- */

#define AT_ONCE ((size_t)1 << 30)

piclock_w_ssize piclock_w_read(int fd, void *bytes, size_t len)
{
    slot *s = slot_held(fd);
    DWORD got = 0;

    if (!s)
        return -1;
    if (!ReadFile(s->handle, bytes, (DWORD)(len < AT_ONCE ? len : AT_ONCE), &got, NULL))
        return failed_as(GetLastError());
    return (piclock_w_ssize)got;
}

piclock_w_ssize piclock_w_write(int fd, const void *bytes, size_t len)
{
    slot *s = slot_held(fd);
    DWORD put = 0;

    if (!s)
        return -1;
    if (!WriteFile(s->handle, bytes, (DWORD)(len < AT_ONCE ? len : AT_ONCE), &put, NULL))
        return failed_as(GetLastError());
    return (piclock_w_ssize)put;
}

piclock_w_ssize piclock_w_pwrite(int fd, const void *bytes, size_t len, piclock_w_off at)
{
    slot *s = slot_held(fd);
    OVERLAPPED where;
    DWORD put = 0;

    if (!s)
        return -1;
    if (at < 0) {
        errno = EINVAL;
        return -1;
    }
    memset(&where, 0, sizeof where);
    where.Offset     = (DWORD)((uint64_t)at & 0xFFFFFFFFUL);
    where.OffsetHigh = (DWORD)((uint64_t)at >> 32);
    if (!WriteFile(s->handle, bytes, (DWORD)(len < AT_ONCE ? len : AT_ONCE), &put, &where))
        return failed_as(GetLastError());
    return (piclock_w_ssize)put;
}

piclock_w_off piclock_w_lseek(int fd, piclock_w_off to, int whence)
{
    slot *s = slot_held(fd);
    LARGE_INTEGER asked, now;

    if (!s)
        return -1;
    asked.QuadPart = to;
    if (!SetFilePointerEx(s->handle, asked, &now, whence == SEEK_SET ? FILE_BEGIN : whence == SEEK_CUR ? FILE_CURRENT : FILE_END))
        return failed_as(GetLastError());
    return (piclock_w_off)now.QuadPart;
}

/* A directory has nothing to flush that this system will take: the engine
 * is told so in the way it lets pass. */
int piclock_w_fsync(int fd)
{
    slot *s = slot_held(fd);

    if (!s)
        return -1;
    if (s->is_dir) {
        errno = EINVAL;
        return -1;
    }
    return FlushFileBuffers(s->handle) ? 0 : failed_as(GetLastError());
}

/* ---- asking ------------------------------------------------------------------------- */

int piclock_w_fstat(int fd, struct piclock_w_stat *st)
{
    slot *s = slot_held(fd);
    BY_HANDLE_FILE_INFORMATION info;

    if (!s)
        return -1;
    if (!GetFileInformationByHandle(s->handle, &info))
        return failed_as(GetLastError());
    filled(st, &info, 0);
    return 0;
}

int piclock_w_fstatat(int parent, const char *name, struct piclock_w_stat *st, int flags)
{
    (void)flags;
    return looked_at(path_inside(parent, name), st);
}

int piclock_w_lstat(const char *path, struct piclock_w_stat *st)
{
    return looked_at(path_given(path), st);
}

int piclock_w_kind(const char *path)
{
    wchar_t *wide = path_given(path);
    DWORD attributes, said = 0;

    if (!wide)
        return -1;
    attributes = GetFileAttributesW(wide);
    if (attributes == INVALID_FILE_ATTRIBUTES)
        said = GetLastError();
    piclock_free(wide);
    if (attributes == INVALID_FILE_ATTRIBUTES)
        return failed_as(said);
    return (attributes & FILE_ATTRIBUTE_DIRECTORY) ? 2 : (attributes & FILE_ATTRIBUTE_DEVICE) ? 0 : 1;
}

FILE *piclock_w_fopen(const char *path, const char *mode)
{
    wchar_t *wide = path_given(path);
    FILE *file;
    int why;

    if (!wide)
        return NULL;
    file = _wfopen(wide, mode[0] == 'w' ? L"wb" : L"rb");
    why  = errno;
    piclock_free(wide);
    errno = why;
    return file;
}

/* ---- making and taking away --------------------------------------------------------- */

static int made_directory(wchar_t *wide)
{
    DWORD said = 0;
    BOOL made;

    if (!wide)
        return -1;
    made = CreateDirectoryW(wide, NULL);
    if (!made)
        said = GetLastError();
    piclock_free(wide);
    return made ? 0 : failed_as(said);
}

int piclock_w_mkdir(const char *path, piclock_w_mode mode)
{
    (void)mode;
    return made_directory(path_given(path));
}

int piclock_w_mkdirat(int parent, const char *name, piclock_w_mode mode)
{
    (void)mode;
    return made_directory(path_inside(parent, name));
}

/* A directory this file holds open cannot be removed by its name, since it
 * is held so that nobody can. The engine removes a directory it still has
 * open, as a POSIX system lets it. So the hold is let go, the directory is
 * removed, and the descriptor is left with nothing behind it, which is all
 * the engine then does with it but close it. Where the directory will not
 * go, it is taken hold of again. 1 where the directory is not one of ours. */
static int removed_through_own(const wchar_t *wide)
{
    DWORD said;
    int i;

    for (i = 0; i < SLOTS; i++) {
        if (!slots[i].taken || !slots[i].is_dir || !slots[i].path || slots[i].handle == INVALID_HANDLE_VALUE
            || wcscmp(slots[i].path, wide) != 0)
            continue;
        CloseHandle(slots[i].handle);
        slots[i].handle = INVALID_HANDLE_VALUE;
        if (RemoveDirectoryW(wide))
            return 0;
        said = GetLastError();
        slots[i].handle = CreateFileW(wide, GENERIC_READ | FILE_WRITE_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL,
                                      OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
        if (slots[i].handle == INVALID_HANDLE_VALUE)
            slots[i].handle = CreateFileW(wide, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, NULL,
                                          OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
        return failed_as(said);
    }
    return 1;
}

static int removed_directory(wchar_t *wide)
{
    DWORD said = 0;
    int answer = 0;

    if (!wide)
        return -1;
    if (!RemoveDirectoryW(wide)) {
        said   = GetLastError();
        answer = 1;
        if (said == ERROR_SHARING_VIOLATION || said == ERROR_ACCESS_DENIED)
            answer = removed_through_own(wide);
        if (answer == 1)
            answer = failed_as(said);
    }
    piclock_free(wide);
    return answer;
}

/* A file that may not be written is one the system will not remove. Its
 * mark is taken off for the removing and put back after it, through a
 * handle that is open across both. The mark is the file's and not the
 * name's: a file with a second name lives on under that one, and is still
 * not to be written. -1 with the system's own word for why, where it does
 * not go. */
static int removed_though_shut(const wchar_t *wide)
{
    FILE_BASIC_INFO basic;
    HANDLE held;
    DWORD was, said = 0;
    BOOL gone = FALSE;

    held = CreateFileW(wide, FILE_READ_ATTRIBUTES | FILE_WRITE_ATTRIBUTES, ALL_MAY, NULL, OPEN_EXISTING,
                       FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    if (held == INVALID_HANDLE_VALUE)
        return -1;
    if (!GetFileInformationByHandleEx(held, FileBasicInfo, &basic, sizeof basic)) {
        said = GetLastError();
    } else {
        was = basic.FileAttributes;
        memset(&basic, 0, sizeof basic);
        basic.FileAttributes = (was & ~(DWORD)FILE_ATTRIBUTE_READONLY) ? (was & ~(DWORD)FILE_ATTRIBUTE_READONLY)
                                                                       : FILE_ATTRIBUTE_NORMAL;
        if (!SetFileInformationByHandle(held, FileBasicInfo, &basic, sizeof basic)) {
            said = GetLastError();
        } else {
            gone = DeleteFileW(wide);
            if (!gone)
                said = GetLastError();
            basic.FileAttributes = was;
            (void)SetFileInformationByHandle(held, FileBasicInfo, &basic, sizeof basic);
        }
    }
    CloseHandle(held);
    SetLastError(said);
    return gone ? 0 : -1;
}

/* A file that may not be written may still be removed, as it may wherever
 * a mode is more than one bit. A link to a directory is removed as a
 * directory is, and is the link that goes. */
static int removed_file(wchar_t *wide)
{
    DWORD said = 0, attributes;
    int answer = 0;

    if (!wide)
        return -1;
    if (!DeleteFileW(wide)) {
        said       = GetLastError();
        attributes = GetFileAttributesW(wide);
        answer     = -1;
        if (said == ERROR_ACCESS_DENIED && attributes != INVALID_FILE_ATTRIBUTES) {
            if ((attributes & FILE_ATTRIBUTE_DIRECTORY) && (attributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
                answer = RemoveDirectoryW(wide) ? 0 : -1;
            } else if (attributes & FILE_ATTRIBUTE_READONLY) {
                answer = removed_though_shut(wide);
            }
            if (answer != 0)
                said = GetLastError();
        }
        if (answer != 0)
            errno = (attributes != INVALID_FILE_ATTRIBUTES && (attributes & FILE_ATTRIBUTE_DIRECTORY)
                     && !(attributes & FILE_ATTRIBUTE_REPARSE_POINT)) ? EISDIR : errno_of(said);
    }
    piclock_free(wide);
    return answer;
}

int piclock_w_rmdir(const char *path)
{
    return removed_directory(path_given(path));
}

int piclock_w_unlink(const char *path)
{
    return removed_file(path_given(path));
}

int piclock_w_unlinkat(int parent, const char *name, int flags)
{
    wchar_t *wide = path_inside(parent, name);

    return (flags & PICLOCK_W_AT_REMOVEDIR) ? removed_directory(wide) : removed_file(wide);
}

/* The new name takes the place of whatever file has it, in one step. */
int piclock_w_rename(const char *from, const char *to)
{
    wchar_t *old_name = path_given(from), *new_name = old_name ? path_given(to) : NULL;
    DWORD said = 0;
    BOOL moved = FALSE;
    int tries;

    /* Whatever else looks at new files, a scanner or an indexer, may have
     * one of them open for a moment, and a directory with an open file in it
     * is not renamed. It is asked again, for a second and a half in all. */
    for (tries = 0; old_name && new_name && !moved && tries < 16; tries++) {
        if (tries)
            Sleep(100);
        moved = MoveFileExW(old_name, new_name, MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH);
        if (!moved) {
            said = GetLastError();
            if (said != ERROR_ACCESS_DENIED && said != ERROR_SHARING_VIOLATION)
                break;
        }
    }
    if (old_name)
        piclock_free(old_name);
    if (!new_name)
        return -1;
    piclock_free(new_name);
    return moved ? 0 : failed_as(said);
}

/* A second name for a file, which fails where the name is taken. A disk
 * with no second names says so, and the engine then goes another way. */
int piclock_w_link(const char *from, const char *to)
{
    wchar_t *old_name = path_given(from), *new_name = old_name ? path_given(to) : NULL;
    DWORD said = 0;
    BOOL linked = FALSE;

    if (old_name && new_name) {
        linked = CreateHardLinkW(new_name, old_name, NULL);
        if (!linked)
            said = GetLastError();
    }
    if (old_name)
        piclock_free(old_name);
    if (!new_name)
        return -1;
    piclock_free(new_name);
    return linked ? 0 : failed_as(said);
}

/* ---- links --------------------------------------------------------------------------- */

typedef struct {
    ULONG  tag;
    USHORT data_len;
    USHORT reserved;
    USHORT substitute_at, substitute_len, print_at, print_len;
} reparse_head;

/* A link that was made before what it points at was there, and so as a link
 * to a file. settled looks at each again. */
typedef struct pending {
    struct pending *next;
    wchar_t        *path, *target;
} pending;

static pending *pendings = NULL;
static volatile LONG pendings_held = 0;

static void pendings_take(void)
{
    while (InterlockedCompareExchange(&pendings_held, 1, 0) != 0)
        Sleep(0);
}

static void pendings_give(void)
{
    InterlockedExchange(&pendings_held, 0);
}

/* Whether a link's target is a directory now. A target that does not begin
 * at a root is looked for from the directory the link is in. */
static int points_at_directory(const wchar_t *link_path, const wchar_t *target)
{
    size_t link_len = wcslen(link_path), target_len = wcslen(target), at, skip;
    wchar_t *joined, *whole;
    DWORD attributes, need;

    if (target[0] == L'\\' || (target_len >= 2 && target[1] == L':')) {
        attributes = GetFileAttributesW(target);
    } else {
        for (at = link_len; at > 0 && link_path[at - 1] != L'\\'; at--)
            ;
        joined = (wchar_t *)piclock_malloc((at + target_len + 1) * sizeof *joined);
        if (!joined)
            return 0;
        memcpy(joined, link_path, at * sizeof *joined);
        memcpy(joined + at, target, (target_len + 1) * sizeof *joined);
        /* Behind its prefix a path is taken as it is written, and one that
         * climbs with two dots leads nowhere. Without the prefix the system
         * works the dots out, for a path it would have taken anyway. */
        skip = at >= 4 && joined[0] == L'\\' && joined[1] == L'\\' && joined[2] == L'?' && joined[3] == L'\\'
            && !(at >= 8 && joined[4] == L'U' && joined[5] == L'N' && joined[6] == L'C' && joined[7] == L'\\') ? 4 : 0;
        need   = GetFullPathNameW(joined + skip, 0, NULL, NULL);
        whole  = need ? (wchar_t *)piclock_malloc(((size_t)need + 1) * sizeof *whole) : NULL;
        if (whole && GetFullPathNameW(joined + skip, need + 1, whole, NULL))
            attributes = GetFileAttributesW(whole);
        else
            attributes = GetFileAttributesW(joined);
        if (whole)
            piclock_free(whole);
        piclock_free(joined);
    }
    return attributes != INVALID_FILE_ATTRIBUTES && (attributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
}

/* The right to make a link without being an administrator is asked for
 * first, and a system too old to know of that is asked again without. */
static BOOL link_made(const wchar_t *path, const wchar_t *target, int to_directory)
{
    DWORD kind = to_directory ? SYMBOLIC_LINK_FLAG_DIRECTORY : 0;

    if (CreateSymbolicLinkW(path, target, kind | SYMBOLIC_LINK_FLAG_ALLOW_UNPRIVILEGED_CREATE))
        return TRUE;
    if (GetLastError() != ERROR_INVALID_PARAMETER)
        return FALSE;
    return CreateSymbolicLinkW(path, target, kind) != 0;
}

int piclock_w_symlinkat(const char *target, int parent, const char *name)
{
    wchar_t *wide = path_inside(parent, name), *aim;
    pending *later;
    size_t units, i;
    DWORD said;
    int to_directory;

    if (!wide)
        return -1;
    aim = widened(target, strlen(target), 0, 0, &units);
    if (!aim) {
        piclock_free(wide);
        return -1;
    }
    for (i = 0; i < units; i++)
        if (aim[i] == L'/')
            aim[i] = L'\\';
    to_directory = points_at_directory(wide, aim);
    if (!link_made(wide, aim, to_directory)) {
        said = GetLastError();
        piclock_free(wide);
        piclock_free(aim);
        return failed_as(said);
    }
    if (to_directory) {
        piclock_free(wide);
        piclock_free(aim);
        return 0;
    }
    /* What it points at may yet be made, and be a directory. */
    later = (pending *)piclock_malloc(sizeof *later);
    if (!later) {
        piclock_free(wide);
        piclock_free(aim);
        return 0;
    }
    later->path   = wide;
    later->target = aim;
    pendings_take();
    later->next = pendings;
    pendings    = later;
    pendings_give();
    return 0;
}

/* The directory a path is in, opened to read its time and to set it again,
 * which asks nothing of whoever else has it open. */
static HANDLE directory_held(const wchar_t *path, FILETIME *when, int *timed)
{
    size_t len = wcslen(path);
    wchar_t *around;
    HANDLE handle = INVALID_HANDLE_VALUE;

    *timed = 0;
    while (len > 0 && path[len - 1] != L'\\')
        len--;
    if (len < 2)
        return handle;
    around = (wchar_t *)piclock_malloc(len * sizeof *around);
    if (!around)
        return handle;
    memcpy(around, path, (len - 1) * sizeof *around);
    around[len - 1] = 0;
    handle = CreateFileW(around, FILE_READ_ATTRIBUTES | FILE_WRITE_ATTRIBUTES, ALL_MAY, NULL, OPEN_EXISTING,
                         FILE_FLAG_BACKUP_SEMANTICS, NULL);
    piclock_free(around);
    if (handle != INVALID_HANDLE_VALUE)
        *timed = GetFileTime(handle, NULL, NULL, when) != 0;
    return handle;
}

void piclock_w_links_settled(int root, int act)
{
    slot *s = slot_of(root);
    pending *mine = NULL, *one, **at;
    FILETIME when, around_when;
    HANDLE handle, around;
    size_t root_len;
    int timed, around_timed;

    if (!s || !s->path)
        return;
    root_len = wcslen(s->path);
    pendings_take();
    for (at = &pendings; *at; ) {
        one = *at;
        if (wcsncmp(one->path, s->path, root_len) == 0 && one->path[root_len] == L'\\') {
            *at       = one->next;
            one->next = mine;
            mine      = one;
        } else {
            at = &one->next;
        }
    }
    pendings_give();
    while (mine) {
        one  = mine;
        mine = one->next;
        if (act && points_at_directory(one->path, one->target)) {
            /* The link keeps the time it was given, and the directory it is
             * in keeps its own, which making a link in it would change. */
            around = directory_held(one->path, &around_when, &around_timed);
            timed  = 0;
            handle = CreateFileW(one->path, FILE_READ_ATTRIBUTES, ALL_MAY, NULL, OPEN_EXISTING,
                                 FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
            if (handle != INVALID_HANDLE_VALUE) {
                timed = GetFileTime(handle, NULL, NULL, &when) != 0;
                CloseHandle(handle);
            }
            if (DeleteFileW(one->path) && link_made(one->path, one->target, 1) && timed) {
                handle = CreateFileW(one->path, FILE_WRITE_ATTRIBUTES, ALL_MAY, NULL, OPEN_EXISTING,
                                     FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
                if (handle != INVALID_HANDLE_VALUE) {
                    (void)SetFileTime(handle, NULL, NULL, &when);
                    CloseHandle(handle);
                }
            }
            if (around != INVALID_HANDLE_VALUE) {
                if (around_timed)
                    (void)SetFileTime(around, NULL, NULL, &around_when);
                CloseHandle(around);
            }
        }
        piclock_free(one->path);
        piclock_free(one->target);
        piclock_free(one);
    }
}

piclock_w_ssize piclock_w_readlinkat(int parent, const char *name, char *target, size_t room)
{
    wchar_t *wide = path_inside(parent, name);
    const wchar_t *text;
    reparse_head head;
    uint8_t *held;
    HANDLE handle;
    DWORD got = 0, said = 0;
    size_t start, units, i;
    int need = 0, fine;

    if (!wide)
        return -1;
    handle = CreateFileW(wide, FILE_READ_ATTRIBUTES, ALL_MAY, NULL, OPEN_EXISTING,
                         FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    if (handle == INVALID_HANDLE_VALUE)
        said = GetLastError();
    piclock_free(wide);
    if (handle == INVALID_HANDLE_VALUE)
        return failed_as(said);
    held = (uint8_t *)piclock_malloc(MAXIMUM_REPARSE_DATA_BUFFER_SIZE);
    if (!held) {
        CloseHandle(handle);
        errno = ENOMEM;
        return -1;
    }
    fine = DeviceIoControl(handle, FSCTL_GET_REPARSE_POINT, NULL, 0, held, MAXIMUM_REPARSE_DATA_BUFFER_SIZE, &got, NULL) != 0;
    if (!fine)
        said = GetLastError();
    CloseHandle(handle);
    if (!fine) {
        piclock_free(held);
        return failed_as(said);
    }
    /* What a link says of its target: where in the names after the head the
     * one the system follows begins, and how long it is, in bytes. A
     * symbolic link has four bytes of flags before its names and a junction
     * has none. */
    if (got < sizeof head) {
        piclock_free(held);
        errno = EINVAL;
        return -1;
    }
    memcpy(&head, held, sizeof head);
    start = sizeof head + (head.tag == IO_REPARSE_TAG_SYMLINK ? 4 : 0);
    if ((head.tag != IO_REPARSE_TAG_SYMLINK && head.tag != IO_REPARSE_TAG_MOUNT_POINT)
        || start + head.substitute_at + head.substitute_len > got || (head.substitute_len & 1)) {
        piclock_free(held);
        errno = EINVAL;
        return -1;
    }
    text  = (const wchar_t *)(void *)(held + start + head.substitute_at);
    units = head.substitute_len / sizeof(wchar_t);
    /* One from a root is written by the system behind four characters of
     * its own, which no path that is given to it has. */
    if (units >= 4 && text[0] == L'\\' && text[1] == L'?' && text[2] == L'?' && text[3] == L'\\') {
        text  += 4;
        units -= 4;
    }
    if (units)
        need = WideCharToMultiByte(CP_UTF8, 0, text, (int)units, target, (int)(room < 0x7FFFFFFF ? room : 0x7FFFFFFF), NULL, NULL);
    if (units && need <= 0) {
        said = GetLastError();
        piclock_free(held);
        errno = said == ERROR_INSUFFICIENT_BUFFER ? ENAMETOOLONG : EILSEQ;
        return -1;
    }
    piclock_free(held);
    for (i = 0; i < (size_t)need; i++)
        if (target[i] == '\\')
            target[i] = '/';
    return (piclock_w_ssize)need;
}

/* ---- modes and times ------------------------------------------------------------------ */

/* The one bit there is: a file that nobody may write is marked so, and one
 * that somebody may is not. A directory has no such bit that means it. */
int piclock_w_fchmod(int fd, piclock_w_mode mode)
{
    slot *s = slot_held(fd);
    FILE_BASIC_INFO basic;
    DWORD wanted;

    if (!s)
        return -1;
    if (s->is_dir)
        return 0;
    if (!GetFileInformationByHandleEx(s->handle, FileBasicInfo, &basic, sizeof basic))
        return failed_as(GetLastError());
    wanted = (mode & 0222) ? (basic.FileAttributes & ~(DWORD)FILE_ATTRIBUTE_READONLY)
                           : (basic.FileAttributes | FILE_ATTRIBUTE_READONLY);
    if (wanted == basic.FileAttributes)
        return 0;
    memset(&basic, 0, sizeof basic);
    basic.FileAttributes = wanted ? wanted : FILE_ATTRIBUTE_NORMAL;
    return SetFileInformationByHandle(s->handle, FileBasicInfo, &basic, sizeof basic) ? 0 : failed_as(GetLastError());
}

int piclock_w_fchmodat(int parent, const char *name, piclock_w_mode mode, int flags)
{
    wchar_t *wide = path_inside(parent, name);
    DWORD attributes, wanted, said = 0;
    BOOL fine = TRUE;

    (void)flags;
    if (!wide)
        return -1;
    attributes = GetFileAttributesW(wide);
    if (attributes == INVALID_FILE_ATTRIBUTES) {
        said = GetLastError();
        fine = FALSE;
    } else if (!(attributes & FILE_ATTRIBUTE_DIRECTORY)) {
        wanted = (mode & 0222) ? (attributes & ~(DWORD)FILE_ATTRIBUTE_READONLY) : (attributes | FILE_ATTRIBUTE_READONLY);
        if (wanted != attributes) {
            fine = SetFileAttributesW(wide, wanted ? wanted : FILE_ATTRIBUTE_NORMAL);
            if (!fine)
                said = GetLastError();
        }
    }
    piclock_free(wide);
    return fine ? 0 : failed_as(said);
}

/* When a thing was last written, set through a handle. When it was last
 * read is left as it is. */
static int timed(HANDLE handle, const struct timespec times[2])
{
    FILETIME when;
    uint64_t ticks;

    if (times[1].tv_nsec == PICLOCK_W_UTIME_OMIT)
        return 0;
    if ((int64_t)times[1].tv_sec < -EPOCH_APART) {
        errno = EINVAL;
        return -1;
    }
    ticks = ((uint64_t)((int64_t)times[1].tv_sec + EPOCH_APART)) * 10000000 + (uint64_t)times[1].tv_nsec / 100;
    when.dwLowDateTime  = (DWORD)(ticks & 0xFFFFFFFFUL);
    when.dwHighDateTime = (DWORD)(ticks >> 32);
    return SetFileTime(handle, NULL, NULL, &when) ? 0 : failed_as(GetLastError());
}

int piclock_w_futimens(int fd, const struct timespec times[2])
{
    slot *s = slot_held(fd);

    return s ? timed(s->handle, times) : -1;
}

int piclock_w_utimensat(int parent, const char *name, const struct timespec times[2], int flags)
{
    wchar_t *wide = path_inside(parent, name);
    HANDLE handle;
    DWORD said = 0;
    int answer, why;

    (void)flags;
    if (!wide)
        return -1;
    handle = CreateFileW(wide, FILE_WRITE_ATTRIBUTES, ALL_MAY, NULL, OPEN_EXISTING,
                         FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    if (handle == INVALID_HANDLE_VALUE)
        said = GetLastError();
    piclock_free(wide);
    if (handle == INVALID_HANDLE_VALUE)
        return failed_as(said);
    answer = timed(handle, times);
    why    = errno;
    CloseHandle(handle);
    errno = why;
    return answer;
}

/* ---- what is in a directory ---------------------------------------------------------- */

struct piclock_w_dir {
    int    fd, begun;
    HANDLE find;
    struct piclock_w_dirent entry;
};

piclock_w_dir *piclock_w_fdopendir(int fd)
{
    slot *s = slot_of(fd);
    piclock_w_dir *dir;

    if (!s)
        return NULL;
    if (!s->is_dir) {
        errno = ENOTDIR;
        return NULL;
    }
    dir = (piclock_w_dir *)piclock_malloc(sizeof *dir);
    if (!dir) {
        errno = ENOMEM;
        return NULL;
    }
    dir->fd    = fd;
    dir->begun = 0;
    dir->find  = INVALID_HANDLE_VALUE;
    return dir;
}

/* The next name, or NULL: with errno as it was when that was the last of
 * them, and set when the system refused. The names are asked for by the
 * directory's path, which cannot have come to name another while it is
 * held open. */
struct piclock_w_dirent *piclock_w_readdir(piclock_w_dir *dir)
{
    WIN32_FIND_DATAW found;
    slot *s = dir ? slot_of(dir->fd) : NULL;
    wchar_t *all;
    size_t len;
    DWORD said;
    BOOL got;

    if (!s || !s->path)
        return NULL;
    if (!dir->begun) {
        len = wcslen(s->path);
        all = (wchar_t *)piclock_malloc((len + 3) * sizeof *all);
        if (!all) {
            errno = ENOMEM;
            return NULL;
        }
        memcpy(all, s->path, len * sizeof *all);
        if (len && all[len - 1] != L'\\')
            all[len++] = L'\\';
        all[len]     = L'*';
        all[len + 1] = 0;
        dir->find  = FindFirstFileW(all, &found);
        said       = dir->find == INVALID_HANDLE_VALUE ? GetLastError() : 0;
        piclock_free(all);
        dir->begun = 1;
        got = dir->find != INVALID_HANDLE_VALUE;
    } else if (dir->find == INVALID_HANDLE_VALUE) {
        return NULL;
    } else {
        got  = FindNextFileW(dir->find, &found);
        said = got ? 0 : GetLastError();
    }
    if (!got) {
        if (said != ERROR_NO_MORE_FILES && said != ERROR_FILE_NOT_FOUND)
            errno = errno_of(said);
        return NULL;
    }
    if (WideCharToMultiByte(CP_UTF8, 0, found.cFileName, -1, dir->entry.d_name, (int)sizeof dir->entry.d_name, NULL, NULL) <= 0) {
        errno = EILSEQ;
        return NULL;
    }
    return &dir->entry;
}

void piclock_w_rewinddir(piclock_w_dir *dir)
{
    if (!dir)
        return;
    if (dir->find != INVALID_HANDLE_VALUE)
        FindClose(dir->find);
    dir->find  = INVALID_HANDLE_VALUE;
    dir->begun = 0;
}

int piclock_w_closedir(piclock_w_dir *dir)
{
    int answer;

    if (!dir) {
        errno = EBADF;
        return -1;
    }
    if (dir->find != INVALID_HANDLE_VALUE)
        FindClose(dir->find);
    answer = piclock_w_close(dir->fd);
    piclock_free(dir);
    return answer;
}

int piclock_w_dirfd(piclock_w_dir *dir)
{
    if (!dir) {
        errno = EBADF;
        return -1;
    }
    return dir->fd;
}

#endif
