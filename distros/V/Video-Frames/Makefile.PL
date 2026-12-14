use 5.010;
use strict;
use warnings;
use ExtUtils::Configure 0.02;

my @src = sort glob 'src/*.c';

my $fsync = <<'C';
#include <unistd.h>
int main(void) { return fsync(1) > 0; }
C

my $fchmod = <<'C';
#include <sys/types.h>
#include <sys/stat.h>
#include <unistd.h>
int main(void) { struct stat s; return fstat(0, &s) > 0 || fchmod(-1, 0600) > 0; }
C

my $fstat = <<'C';
#include <sys/types.h>
#include <sys/stat.h>
#include <stdio.h>
int main(void) { struct stat s; return stat(".", &s) != 0 || fstat(fileno(stdin), &s) != 0 || S_ISREG(s.st_mode) > 1 || S_ISDIR(s.st_mode) > 1; }
C

my $clock_monotonic = <<'C';
#include <time.h>
int main(void) { struct timespec t; return clock_gettime(CLOCK_MONOTONIC, &t) != 0; }
C

my $termios = <<'C';
#include <sys/types.h>
#include <sys/time.h>
#include <sys/select.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <signal.h>
#include <unistd.h>
int main(void) { struct termios t; struct winsize w; struct sigaction a; fd_set s; FD_ZERO(&s); (void)a; (void)w; return tcgetattr(0, &t) > 0 && isatty(0) > 1; }
C

WriteMakefile(
    NAME             => 'Video::Frames',
    AUTHOR           => 'LNATION <email@lnation.org>',
    VERSION_FROM     => 'lib/Video/Frames.pm',
    LICENSE          => 'artistic_2',
    MIN_PERL_VERSION => '5.010',
    TEST_REQUIRES    => {
        'Test::More'          => '0.88',
        'ExtUtils::Configure' => '0.02',
    },
    PREREQ_PM => {
        'Ex::Op' => '0.03',
    },
    XS       => { 'Frames.xs' => 'Frames.c' },
    INC      => '-I. -Iinclude',
    provides => ['include/vidfrm_abi.h'],
    objects  => ['src/*.c'],
    config_h => { file => 'include/vidfrm/config.h', guard => 'VIDFRM_CONFIG_H' },
    probes   => [
        { name => 'fsync', code => $fsync, as => 'perl', os => '!MSWin32',
          define => 'VIDFRM_HAVE_FSYNC' },
        { name => 'fstat', code => $fstat, as => 'perl', os => '!MSWin32',
          define => 'VIDFRM_HAVE_FSTAT' },
        { name => 'fchmod', code => $fchmod, as => 'perl', os => '!MSWin32',
          define => 'VIDFRM_HAVE_FCHMOD' },
        { name => 'clock_monotonic', code => $clock_monotonic, as => 'perl', os => '!MSWin32',
          define => 'VIDFRM_HAVE_CLOCK_MONOTONIC' },
        { name => 'termios', code => $termios, as => 'perl', os => '!MSWin32',
          define => 'VIDFRM_HAVE_TERMIOS' },
    ],
    clean     => { FILES => 'ctest/vidfrm_ctest$(EXE_EXT) t/abi-build-*' },
    postamble => "ctest : \$(EUC_HEADERS) FORCE\n"
               . "\t\$(CC) -O2 -Wall -Wextra -DVIDFRM_MEASURE -Iinclude -o ctest/vidfrm_ctest\$(EXE_EXT) "
               . "@src ctest/main.c\n"
               . "\tctest/vidfrm_ctest\$(EXE_EXT)\n",
);
