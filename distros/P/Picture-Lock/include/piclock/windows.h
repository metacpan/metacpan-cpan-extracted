/* windows.h - the calls of a POSIX system that the engine makes, as Windows
 * has them.
 *
 * tree.c and container.c are written to POSIX. They open a directory and
 * then everything in it by its name and that directory's handle, follow no
 * link, and set modes and times through handles. Windows has all of that
 * under other names. The walk, the filling of a directory and the order in
 * which a lock puts its parts on a disk are not written a second time for
 * it: the two files are compiled on Windows as they stand, against the
 * functions below, which are the ones they call. What every other system
 * tests is then what runs on Windows, down to these few calls.
 *
 * WHAT IS NOT THE SAME, and it is said again at each:
 *
 *   A name is UTF-16 on the disk and UTF-8 in here. A path the caller gives
 *   is read as UTF-8, and where it is not UTF-8, as text in the system's
 *   own code page.
 *
 *   There is no openat. A name is joined to the path of the directory it is
 *   in, which is held open in a way that lets nobody rename it, remove it
 *   or put another in its place meanwhile. No link is followed on the way to
 *   anything. While a directory is being walked or filled, then, another
 *   program cannot rename or remove it, nor any directory above it.
 *
 *   A mode is one bit: whether a file may be written. A file that may not
 *   is 0444 and every other file 0644, a directory is 0755, and a mode that
 *   is given to a file sets or clears that bit and no other.
 *
 *   A link is made only by whoever has the right to make one. A link to a
 *   directory and a link to a file are two kinds there, and which one a
 *   link is cannot be known before what it points at exists, so the kind
 *   is put right when the directory has been filled.
 *
 *   What is made has the permissions of the directory it is made in. No
 *   "for its owner alone" is to be had from a mode.
 *
 * A descriptor here is a small number of this file's own. It is not one the
 * C library knows, and nothing but the functions below takes it.
 *
 * Nothing in this header is of Windows itself: no type and no macro of the
 * system's comes in with it. */
#ifndef PICLOCK_WINDOWS_H
#define PICLOCK_WINDOWS_H

/* 1 where the engine's calls to a disk go to the functions below, and 0 on
 * every other system, where this header holds nothing else. */
int piclock_windows_here(void);

#if defined(_WIN32)

#include <errno.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

typedef int64_t  piclock_w_off;
typedef intptr_t piclock_w_ssize;
typedef uint32_t piclock_w_mode;

struct piclock_w_stat {
    uint32_t st_mode;
    uint32_t st_nlink;
    uint64_t st_dev, st_ino;
    int64_t  st_size;
    int64_t  st_mtime;
    long     st_mtimensec;
};

/* The longest name is 255 units of UTF-16, each of which is three bytes of
 * UTF-8 at the most. */
struct piclock_w_dirent {
    char d_name[255 * 3 + 1];
};

typedef struct piclock_w_dir piclock_w_dir;

#define PICLOCK_W_FDCWD             (-100)
#define PICLOCK_W_O_RDONLY          0
#define PICLOCK_W_O_WRONLY          1
#define PICLOCK_W_O_RDWR            2
#define PICLOCK_W_O_CREAT           0x0100
#define PICLOCK_W_O_EXCL            0x0200
#define PICLOCK_W_O_DIRECTORY       0x1000
#define PICLOCK_W_O_NOFOLLOW        0x2000
#define PICLOCK_W_AT_SYMLINK_NOFOLLOW 0x0100
#define PICLOCK_W_AT_REMOVEDIR      0x0200
#define PICLOCK_W_UTIME_OMIT        ((1L << 30) - 2L)
#define PICLOCK_W_IFMT              0170000
#define PICLOCK_W_IFDIR             0040000
#define PICLOCK_W_IFREG             0100000
#define PICLOCK_W_IFLNK             0120000

/* Each answers as the call it is named for answers, with errno set from
 * what the system said. A mode given where something is made is not used:
 * see above. */
int piclock_w_open(const char *path, int flags, ...);
int piclock_w_openat(int parent, const char *name, int flags, ...);
int piclock_w_close(int fd);
piclock_w_ssize piclock_w_read(int fd, void *bytes, size_t len);
piclock_w_ssize piclock_w_write(int fd, const void *bytes, size_t len);
piclock_w_ssize piclock_w_pwrite(int fd, const void *bytes, size_t len, piclock_w_off at);
piclock_w_off piclock_w_lseek(int fd, piclock_w_off to, int whence);
int piclock_w_fsync(int fd);
int piclock_w_fstat(int fd, struct piclock_w_stat *st);
int piclock_w_fstatat(int parent, const char *name, struct piclock_w_stat *st, int flags);
int piclock_w_lstat(const char *path, struct piclock_w_stat *st);
int piclock_w_mkdir(const char *path, piclock_w_mode mode);
int piclock_w_mkdirat(int parent, const char *name, piclock_w_mode mode);
int piclock_w_rmdir(const char *path);
int piclock_w_unlink(const char *path);
int piclock_w_unlinkat(int parent, const char *name, int flags);
int piclock_w_rename(const char *from, const char *to);
int piclock_w_link(const char *from, const char *to);
int piclock_w_symlinkat(const char *target, int parent, const char *name);
piclock_w_ssize piclock_w_readlinkat(int parent, const char *name, char *target, size_t room);
int piclock_w_fchmod(int fd, piclock_w_mode mode);
int piclock_w_fchmodat(int parent, const char *name, piclock_w_mode mode, int flags);
int piclock_w_futimens(int fd, const struct timespec times[2]);
int piclock_w_utimensat(int parent, const char *name, const struct timespec times[2], int flags);
piclock_w_dir *piclock_w_fdopendir(int fd);
struct piclock_w_dirent *piclock_w_readdir(piclock_w_dir *dir);
void piclock_w_rewinddir(piclock_w_dir *dir);
int piclock_w_closedir(piclock_w_dir *dir);
int piclock_w_dirfd(piclock_w_dir *dir);

/* A file opened for a FILE, by a path that is read as every path here is.
 * mode is "rb" or "wb". */
FILE *piclock_w_fopen(const char *path, const char *mode);

/* What a path names: 1 a file, 2 a directory, 0 anything else, and -1 with
 * errno where it cannot be looked at. A link is followed. */
int piclock_w_kind(const char *path);

/* When a directory has been filled: every link that was made in it before
 * what it points at was there is looked at again, and one that turned out to
 * point at a directory is made again as the kind of link that does. root is
 * the descriptor of the directory that was filled, which is still open.
 * With act 0 they are only forgotten, as after a filling that failed. */
void piclock_w_links_settled(int root, int act);

/* FOR TESTS: how many descriptors are open, which is none when nothing is
 * being locked or unlocked. */
int piclock_w_open_count(void);

/* The file that compiles against these as against POSIX says so first. */
#if defined(PICLOCK_WINDOWS_AS_POSIX)

#define PICLOCK_HAVE_ST_MTIMENSEC 1

#undef  stat
#define stat            piclock_w_stat
#undef  dirent
#define dirent          piclock_w_dirent
#undef  DIR
#define DIR             piclock_w_dir
#undef  off_t
#define off_t           piclock_w_off
#undef  ssize_t
#define ssize_t         piclock_w_ssize
#undef  mode_t
#define mode_t          piclock_w_mode

#undef  open
#define open            piclock_w_open
#undef  openat
#define openat          piclock_w_openat
#undef  close
#define close           piclock_w_close
#undef  read
#define read            piclock_w_read
#undef  write
#define write           piclock_w_write
#undef  pwrite
#define pwrite          piclock_w_pwrite
#undef  lseek
#define lseek           piclock_w_lseek
#undef  fsync
#define fsync           piclock_w_fsync
#undef  fstat
#define fstat           piclock_w_fstat
#undef  fstatat
#define fstatat         piclock_w_fstatat
#undef  lstat
#define lstat           piclock_w_lstat
#undef  mkdir
#define mkdir           piclock_w_mkdir
#undef  mkdirat
#define mkdirat         piclock_w_mkdirat
#undef  rmdir
#define rmdir           piclock_w_rmdir
#undef  unlink
#define unlink          piclock_w_unlink
#undef  unlinkat
#define unlinkat        piclock_w_unlinkat
#undef  rename
#define rename          piclock_w_rename
#undef  link
#define link            piclock_w_link
#undef  symlinkat
#define symlinkat       piclock_w_symlinkat
#undef  readlinkat
#define readlinkat      piclock_w_readlinkat
#undef  fchmod
#define fchmod          piclock_w_fchmod
#undef  fchmodat
#define fchmodat        piclock_w_fchmodat
#undef  futimens
#define futimens        piclock_w_futimens
#undef  utimensat
#define utimensat       piclock_w_utimensat
#undef  fdopendir
#define fdopendir       piclock_w_fdopendir
#undef  readdir
#define readdir         piclock_w_readdir
#undef  rewinddir
#define rewinddir       piclock_w_rewinddir
#undef  closedir
#define closedir        piclock_w_closedir
#undef  dirfd
#define dirfd           piclock_w_dirfd

#undef  AT_FDCWD
#define AT_FDCWD            PICLOCK_W_FDCWD
#undef  AT_SYMLINK_NOFOLLOW
#define AT_SYMLINK_NOFOLLOW PICLOCK_W_AT_SYMLINK_NOFOLLOW
#undef  AT_REMOVEDIR
#define AT_REMOVEDIR        PICLOCK_W_AT_REMOVEDIR
#undef  O_RDONLY
#define O_RDONLY            PICLOCK_W_O_RDONLY
#undef  O_WRONLY
#define O_WRONLY            PICLOCK_W_O_WRONLY
#undef  O_RDWR
#define O_RDWR              PICLOCK_W_O_RDWR
#undef  O_CREAT
#define O_CREAT             PICLOCK_W_O_CREAT
#undef  O_EXCL
#define O_EXCL              PICLOCK_W_O_EXCL
#undef  O_DIRECTORY
#define O_DIRECTORY         PICLOCK_W_O_DIRECTORY
#undef  O_NOFOLLOW
#define O_NOFOLLOW          PICLOCK_W_O_NOFOLLOW
#undef  O_NONBLOCK
#define O_NONBLOCK          0
#undef  O_CLOEXEC
#define O_CLOEXEC           0
#undef  UTIME_OMIT
#define UTIME_OMIT          PICLOCK_W_UTIME_OMIT

#undef  S_ISDIR
#define S_ISDIR(mode)   (((mode) & PICLOCK_W_IFMT) == PICLOCK_W_IFDIR)
#undef  S_ISREG
#define S_ISREG(mode)   (((mode) & PICLOCK_W_IFMT) == PICLOCK_W_IFREG)
#undef  S_ISLNK
#define S_ISLNK(mode)   (((mode) & PICLOCK_W_IFMT) == PICLOCK_W_IFLNK)
/* A directory here holds no device, pipe or socket: these are asked of a
 * mode and are never so. */
#undef  S_ISCHR
#define S_ISCHR(mode)   (((mode) & PICLOCK_W_IFMT) == 0020000)
#undef  S_ISBLK
#define S_ISBLK(mode)   (((mode) & PICLOCK_W_IFMT) == 0060000)
#undef  S_ISFIFO
#define S_ISFIFO(mode)  (((mode) & PICLOCK_W_IFMT) == 0010000)
#undef  S_ISSOCK
#define S_ISSOCK(mode)  (((mode) & PICLOCK_W_IFMT) == 0140000)

#ifndef ELOOP
#define ELOOP EINVAL
#endif
#ifndef ENOTEMPTY
#define ENOTEMPTY EEXIST
#endif
#ifndef EOVERFLOW
#define EOVERFLOW EINVAL
#endif

#endif /* PICLOCK_WINDOWS_AS_POSIX */

#endif /* _WIN32 */

#endif
