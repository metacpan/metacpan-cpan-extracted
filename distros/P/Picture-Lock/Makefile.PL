use 5.010;
use strict;
use warnings;
use ExtUtils::Configure 0.03;

my @src      = sort glob 'src/*.c';
my $win_libs = $^O eq 'MSWin32' ? '-lbcrypt' : '';

my $fstat = <<'C';
#include <sys/types.h>
#include <sys/stat.h>
#include <stdio.h>
int main(void) { struct stat s; return stat(".", &s) != 0 || fstat(fileno(stdin), &s) != 0 || S_ISREG(s.st_mode) > 1 || S_ISDIR(s.st_mode) > 1; }
C

my $openat = <<'C';
#include <sys/types.h>
#include <sys/stat.h>
#include <dirent.h>
#include <fcntl.h>
#include <unistd.h>
int main(void) {
    struct stat s;
    char b[8];
    int fd = openat(AT_FDCWD, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    DIR *d = fdopendir(fd);
    return fstatat(fd, "x", &s, AT_SYMLINK_NOFOLLOW) + mkdirat(fd, "x", 0700)
        + symlinkat("x", fd, "y") + (int)readlinkat(fd, "y", b, sizeof b) + dirfd(d);
}
C

my $utimensat = <<'C';
#include <sys/types.h>
#include <sys/stat.h>
#include <fcntl.h>
int main(void) {
    struct timespec t[2];
    t[0].tv_sec = 0; t[0].tv_nsec = UTIME_OMIT; t[1].tv_sec = 0; t[1].tv_nsec = 0;
    return futimens(0, t) + utimensat(AT_FDCWD, "x", t, AT_SYMLINK_NOFOLLOW);
}
C

my $st_mtim = <<'C';
#include <sys/types.h>
#include <sys/stat.h>
int main(void) { struct stat s; s.st_mtim.tv_nsec = 0; return (int)s.st_mtim.tv_nsec; }
C

my $st_mtimespec = <<'C';
#include <sys/types.h>
#include <sys/stat.h>
int main(void) { struct stat s; s.st_mtimespec.tv_nsec = 0; return (int)s.st_mtimespec.tv_nsec; }
C

my $st_mtimensec = <<'C';
#include <sys/types.h>
#include <sys/stat.h>
int main(void) { struct stat s; s.st_mtimensec = 0; return (int)s.st_mtimensec; }
C

my $termios = <<'C';
#include <signal.h>
#include <termios.h>
#include <unistd.h>
int main(void) {
    struct termios t;
    struct sigaction s;
    return tcgetattr(0, &t) == 0 && tcsetattr(0, TCSAFLUSH, &t) != 0 && sigaction(SIGINT, NULL, &s) != 0;
}
C

my $screen = <<'C';
#include <sys/types.h>
#include <sys/ioctl.h>
#include <sys/select.h>
#include <sys/time.h>
#include <fcntl.h>
#include <signal.h>
#include <termios.h>
#include <unistd.h>
int main(void) {
    struct termios t;
    struct winsize w;
    struct sigaction s;
    struct timeval none;
    fd_set look;
    FD_ZERO(&look);
    FD_SET(0, &look);
    none.tv_sec = 0;
    none.tv_usec = 0;
    return tcgetattr(0, &t) == 0 && ioctl(0, TIOCGWINSZ, &w) != 0 && select(1, &look, NULL, NULL, &none) < 0
        && sigaction(SIGWINCH, NULL, &s) != 0 && open("/dev/tty", O_RDWR | O_NOCTTY) < 0;
}
C

my $clock_monotonic = <<'C';
#include <time.h>
int main(void) { struct timespec t; return clock_gettime(CLOCK_MONOTONIC, &t) != 0 || t.tv_nsec < 0; }
C

my $gettimeofday = <<'C';
#include <stddef.h>
#include <sys/time.h>
int main(void) { struct timeval t; return gettimeofday(&t, NULL) != 0 || t.tv_usec < 0; }
C

my $mach_vm = <<'C';
#include <mach/mach.h>
int main(void) {
    vm_statistics64_data_t vm;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    vm_size_t page = 0;
    mach_port_t host = mach_host_self();
    return host_page_size(host, &page) != KERN_SUCCESS
        || host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &count) != KERN_SUCCESS
        || vm.free_count + vm.inactive_count == 0;
}
C

my $avphys_pages = <<'C';
#include <unistd.h>
int main(void) { return sysconf(_SC_AVPHYS_PAGES) <= 0 || sysconf(_SC_PAGESIZE) <= 0; }
C

my $phys_pages = <<'C';
#include <unistd.h>
int main(void) { return sysconf(_SC_PHYS_PAGES) <= 0 || sysconf(_SC_PAGESIZE) <= 0; }
C

my $offsets = <<'C';
#include <sys/types.h>
#include <sys/stat.h>
#include <unistd.h>
typedef char long_enough[sizeof(off_t) >= 8 ? 1 : -1];
int main(void) { struct stat s; return sizeof s.st_size < 8; }
C

my @everywhere_but_windows = (as => 'perl', os => '!MSWin32');

WriteMakefile(
    NAME             => 'Picture::Lock',
    AUTHOR           => 'LNATION <email@lnation.org>',
    VERSION_FROM     => 'lib/Picture/Lock.pm',
    LICENSE          => 'artistic_2',
    MIN_PERL_VERSION => '5.010',
    TEST_REQUIRES    => {
        'Test::More'          => '0.88',
        'ExtUtils::Configure' => '0.03',
    },
    PREREQ_PM => {
        'Ex::Op' => '0.03',
    },
    EXE_FILES => ['bin/piclock'],
    XS        => { 'Lock.xs' => 'Lock.c' },
    INC       => '-I. -Iinclude',
    uses      => [
        { name => 'Crypt::Symmetric::Primitives', version => '0.01', header => 'symprim_abi.h', private => 1 },
        { name => 'Image::Pixels', version => '0.01', header => 'imgpix_abi.h', private => 1 },
    ],
    provides => ['include/piclock_abi.h'],
    objects  => ['src/*.c'],
    config_h => { file => 'include/piclock/config.h', guard => 'PICLOCK_CONFIG_H' },
    probes   => [
        { name => 'fstat', code => $fstat, @everywhere_but_windows,
          define => 'PICLOCK_HAVE_FSTAT' },
        { name => 'openat', code => $openat, @everywhere_but_windows,
          define => 'PICLOCK_HAVE_OPENAT' },
        { name => 'utimensat', code => $utimensat, @everywhere_but_windows,
          define => 'PICLOCK_HAVE_UTIMENSAT' },
        { name => 'st_mtim', code => $st_mtim, @everywhere_but_windows,
          define => 'PICLOCK_HAVE_ST_MTIM' },
        { name => 'st_mtimespec', code => $st_mtimespec, @everywhere_but_windows,
          define => 'PICLOCK_HAVE_ST_MTIMESPEC' },
        { name => 'st_mtimensec', code => $st_mtimensec, @everywhere_but_windows,
          define => 'PICLOCK_HAVE_ST_MTIMENSEC' },
        { name => 'termios', code => $termios, @everywhere_but_windows,
          define => 'PICLOCK_HAVE_TERMIOS' },
        { name => 'screen', code => $screen, @everywhere_but_windows,
          define => 'PICLOCK_HAVE_SCREEN' },
        { name => 'large_files', os => '!MSWin32', first => [
            { code => $offsets },
            { code => "#define _FILE_OFFSET_BITS 64\n$offsets", define => '_FILE_OFFSET_BITS=64' },
        ] },
        { name => 'clock_monotonic', code => $clock_monotonic, @everywhere_but_windows,
          define => 'PICLOCK_HAVE_CLOCK_MONOTONIC' },
        { name => 'gettimeofday', code => $gettimeofday, @everywhere_but_windows,
          define => 'PICLOCK_HAVE_GETTIMEOFDAY' },
        { name => 'mach_vm', code => $mach_vm, @everywhere_but_windows,
          define => 'PICLOCK_HAVE_MACH_VM' },
        { name => 'avphys_pages', code => $avphys_pages, @everywhere_but_windows,
          define => 'PICLOCK_HAVE_AVPHYS_PAGES' },
        { name => 'phys_pages', code => $phys_pages, @everywhere_but_windows,
          define => 'PICLOCK_HAVE_PHYS_PAGES' },
    ],
    clean     => { FILES => 'ctest/piclock_ctest$(EXE_EXT)' },
    postamble => "ctest : \$(EUC_HEADERS) FORCE\n"
               . "\t\@test -n \"\$(SYMPRIM_SRC)\" -a -n \"\$(IMGPIX_SRC)\" || { "
               . "echo 'make ctest needs SYMPRIM_SRC and IMGPIX_SRC, the src directories of a Crypt-Symmetric-Primitives tree'; "
               . "echo 'and of an Image-Pixels tree in which perl Makefile.PL has been run:'; "
               . "echo 'make ctest SYMPRIM_SRC=/path/to/Crypt-Symmetric-Primitives/src IMGPIX_SRC=/path/to/Image-Pixels/src'; "
               . "exit 1; }\n"
               . "\t\$(CC) -Wall -Wextra -Iinclude -I\$(SYMPRIM_SRC)/../include -I\$(IMGPIX_SRC)/../include "
               . "-o ctest/piclock_ctest\$(EXE_EXT) "
               . "@src \$(SYMPRIM_SRC)/*.c \$(IMGPIX_SRC)/*.c ctest/main.c $win_libs\n"
               . "\tctest/piclock_ctest\$(EXE_EXT)\n",
);
