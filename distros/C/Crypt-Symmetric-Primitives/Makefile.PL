use 5.010;
use strict;
use warnings;
use ExtUtils::Configure 0.03;

my @src      = sort glob 'src/*.c';
my $win_libs = $^O eq 'MSWin32' ? '-lbcrypt' : '';

my $sys_random_h = <<'C';
#include <sys/types.h>
#include <sys/random.h>
int main(void) { return 0; }
C

my $getrandom = <<'C';
#include <sys/types.h>
#include <unistd.h>
%s
int main(void) { char b[8]; return getrandom(b, sizeof b, 0) < 0; }
C

my $getentropy = <<'C';
#include <sys/types.h>
#include <unistd.h>
%s
int main(void) { char b[8]; return getentropy(b, sizeof b) != 0; }
C

my $arc4random_buf = <<'C';
#include <stdlib.h>
int main(void) { char b[8]; arc4random_buf(b, sizeof b); return 0; }
C

my $explicit_bzero = <<'C';
#include <string.h>
#include <strings.h>
int main(void) { char b[8]; explicit_bzero(b, sizeof b); return b[0]; }
C

my $memset_s = <<'C';
#define __STDC_WANT_LIB_EXT1__ 1
#include <string.h>
int main(void) { char b[8]; return memset_s(b, sizeof b, 0, sizeof b); }
C

my $mlock = <<'C';
#include <sys/types.h>
#include <sys/mman.h>
#include <unistd.h>
int main(void) { char b[8]; mlock(b, sizeof b); munlock(b, sizeof b); return sysconf(_SC_PAGESIZE) < 0; }
C

my @everywhere_but_windows = (as => 'perl', os => '!MSWin32');
my @with_and_without = ("#include <sys/random.h>\n", '');

WriteMakefile(
    NAME             => 'Crypt::Symmetric::Primitives',
    AUTHOR           => 'LNATION <email@lnation.org>',
    VERSION_FROM     => 'lib/Crypt/Symmetric/Primitives.pm',
    LICENSE          => 'artistic_2',
    MIN_PERL_VERSION => '5.010',
    TEST_REQUIRES    => {
        'Test::More'          => '0.88',
        'ExtUtils::Configure' => '0.03',
    },
    PREREQ_PM => {
        'Ex::Op' => '0.03',
    },
    XS  => { 'Primitives.xs' => 'Primitives.c' },
    INC => '-I. -Iinclude',
    ($win_libs ? (LIBS => [$win_libs]) : ()),
    provides => ['include/symprim_abi.h'],
    objects  => ['src/*.c'],
    config_h => { file => 'include/symprim/config.h', guard => 'SYMPRIM_CONFIG_H' },
    probes   => [
        { name => 'sys_random_h', code => $sys_random_h, @everywhere_but_windows,
          define => 'SYMPRIM_HAVE_SYS_RANDOM_H' },
        { name => 'getrandom', @everywhere_but_windows, define => 'SYMPRIM_HAVE_GETRANDOM',
          first => [ map { { code => sprintf $getrandom, $_ } } @with_and_without ] },
        { name => 'getentropy', @everywhere_but_windows, define => 'SYMPRIM_HAVE_GETENTROPY',
          first => [ map { { code => sprintf $getentropy, $_ } } @with_and_without ] },
        { name => 'arc4random_buf', code => $arc4random_buf, @everywhere_but_windows,
          define => 'SYMPRIM_HAVE_ARC4RANDOM_BUF' },
        { name => 'explicit_bzero', code => $explicit_bzero, @everywhere_but_windows,
          define => 'SYMPRIM_HAVE_EXPLICIT_BZERO' },
        { name => 'memset_s', code => $memset_s, @everywhere_but_windows,
          define => 'SYMPRIM_HAVE_MEMSET_S' },
        { name => 'mlock', code => $mlock, @everywhere_but_windows,
          define => 'SYMPRIM_HAVE_MLOCK' },
    ],
    clean     => { FILES => 'ctest/symprim_ctest$(EXE_EXT) t/abi-build-*' },
    postamble => "ctest : \$(EUC_HEADERS) FORCE\n"
               . "\t\$(CC) -Wall -Wextra -Iinclude -o ctest/symprim_ctest\$(EXE_EXT) "
               . "@src ctest/main.c $win_libs\n"
               . "\tctest/symprim_ctest\$(EXE_EXT)\n",
);
