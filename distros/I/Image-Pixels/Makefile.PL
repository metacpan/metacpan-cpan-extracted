use 5.010;
use strict;
use warnings;
use ExtUtils::Configure 0.03;

my @src = sort glob 'src/*.c';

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

my $fstat = <<'C';
#include <sys/types.h>
#include <sys/stat.h>
#include <stdio.h>
int main(void) { struct stat s; return stat(".", &s) != 0 || fstat(fileno(stdin), &s) != 0 || S_ISREG(s.st_mode) > 1 || S_ISDIR(s.st_mode) > 1; }
C

my @everywhere_but_windows = (as => 'perl', os => '!MSWin32');

WriteMakefile(
    NAME             => 'Image::Pixels',
    AUTHOR           => 'LNATION <email@lnation.org>',
    VERSION_FROM     => 'lib/Image/Pixels.pm',
    LICENSE          => 'artistic_2',
    MIN_PERL_VERSION => '5.010',
    TEST_REQUIRES    => {
        'Test::More'          => '0.88',
        'ExtUtils::Configure' => '0.03',
    },
    PREREQ_PM => {
        'Ex::Op' => '0.03',
    },
    XS       => { 'Pixels.xs' => 'Pixels.c' },
    INC      => '-I. -Iinclude',
    provides => ['include/imgpix_abi.h'],
    objects  => ['src/*.c'],
    config_h => { file => 'include/imgpix/config.h', guard => 'IMGPIX_CONFIG_H' },
    probes   => [
        { name => 'explicit_bzero', code => $explicit_bzero, @everywhere_but_windows,
          define => 'IMGPIX_HAVE_EXPLICIT_BZERO' },
        { name => 'memset_s', code => $memset_s, @everywhere_but_windows,
          define => 'IMGPIX_HAVE_MEMSET_S' },
        { name => 'fstat', code => $fstat, @everywhere_but_windows,
          define => 'IMGPIX_HAVE_FSTAT' },
    ],
    clean     => { FILES => 'ctest/imgpix_ctest$(EXE_EXT) t/abi-build-*' },
    postamble => "ctest : \$(EUC_HEADERS) FORCE\n"
               . "\t\$(CC) -Wall -Wextra -Iinclude -o ctest/imgpix_ctest\$(EXE_EXT) "
               . "@src ctest/main.c\n"
               . "\tctest/imgpix_ctest\$(EXE_EXT)\n",
);
