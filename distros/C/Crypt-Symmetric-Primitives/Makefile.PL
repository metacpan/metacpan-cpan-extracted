use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::Depends;
use Config;
use File::Find ();
use File::Spec;
use File::Temp ();

# The engine is plain C under src/, one object a file, and never sees perl.h.
# Primitives.xs sits at the top of the dist and the build is the
# single-extension one. MakeMaker's own .c rule drops an object in the current
# directory, so each src/ object gets a rule of its own in the postamble.
#
# The globs run at CONFIGURE time: re-run Makefile.PL after adding a file.
my @src     = sort glob('src/*.c');
my @objects = map { (my $o = $_) =~ s/\.c\z/\$(OBJ_EXT)/; $o } @src;
my @headers = ('include/symprim/config.h', 'include/symprim_abi.h',
               grep { $_ ne 'include/symprim/config.h' } sort glob('include/symprim/*.h'));
my @xs      = sort glob('xs/*.xs');

# ---- probes -------------------------------------------------------------- *
# Each one COMPILES AND LINKS a program: a function a header declares and the
# C library lacks must not be chosen. The answers go to
# include/symprim/config.h, which the module build and `make ctest` both read.
my $devnull = File::Spec->devnull;
my $tmp     = File::Temp::tempdir(CLEANUP => 1);

sub probe {
    my ($name, $code) = @_;
    my $c   = File::Spec->catfile($tmp, "$name.c");
    my $exe = File::Spec->catfile($tmp, "$name$Config{_exe}");
    open my $fh, '>', $c or die "cannot write $c: $!";
    print {$fh} $code;
    close $fh;
    my $ok = system(qq{$Config{cc} $Config{ccflags} -o "$exe" "$c" >$devnull 2>&1}) == 0
        && -e $exe;
    printf "probe %-18s %s\n", $name, $ok ? 'yes' : 'no';
    return $ok;
}

my %have;
if ($^O ne 'MSWin32') {
    $have{SYS_RANDOM_H} = probe('sys_random_h', <<'C');
#include <sys/types.h>
#include <sys/random.h>
int main(void) { return 0; }
C
    my $random_h = $have{SYS_RANDOM_H} ? "#include <sys/random.h>\n" : '';
    $have{GETRANDOM} = probe('getrandom', <<"C");
#include <sys/types.h>
#include <unistd.h>
$random_h
int main(void) { char b[8]; return getrandom(b, sizeof b, 0) < 0; }
C
    $have{GETENTROPY} = probe('getentropy', <<"C");
#include <sys/types.h>
#include <unistd.h>
$random_h
int main(void) { char b[8]; return getentropy(b, sizeof b) != 0; }
C
    $have{ARC4RANDOM_BUF} = probe('arc4random_buf', <<'C');
#include <stdlib.h>
int main(void) { char b[8]; arc4random_buf(b, sizeof b); return 0; }
C
    $have{EXPLICIT_BZERO} = probe('explicit_bzero', <<'C');
#include <string.h>
#include <strings.h>
int main(void) { char b[8]; explicit_bzero(b, sizeof b); return b[0]; }
C
    $have{MEMSET_S} = probe('memset_s', <<'C');
#define __STDC_WANT_LIB_EXT1__ 1
#include <string.h>
int main(void) { char b[8]; return memset_s(b, sizeof b, 0, sizeof b); }
C
    $have{MLOCK} = probe('mlock', <<'C');
#include <sys/types.h>
#include <sys/mman.h>
#include <unistd.h>
int main(void) { char b[8]; mlock(b, sizeof b); munlock(b, sizeof b); return sysconf(_SC_PAGESIZE) < 0; }
C
}

{
    my $path = 'include/symprim/config.h';
    open my $fh, '>', $path or die "cannot write $path: $!";
    print {$fh} "/* Written by Makefile.PL. Do not edit. */\n";
    print {$fh} "#ifndef SYMPRIM_CONFIG_H\n#define SYMPRIM_CONFIG_H\n";
    print {$fh} "#define SYMPRIM_HAVE_$_ 1\n" for grep { $have{$_} } sort keys %have;
    print {$fh} "#endif\n";
    close $fh;
}

my $win_libs = $^O eq 'MSWin32' ? '-lbcrypt' : '';

# ---- the header another extension is given -------------------------------- *
# include/symprim_abi.h is the whole of what a consumer compiles against. The
# table it describes is asked for when the consumer loads, by
# Crypt::Symmetric::Primitives::_abi_ptr, so nothing is linked and no symbol
# is exported by name. ExtUtils::Depends puts the header beside the built
# module, in Crypt/Symmetric/Primitives/Install/, and writes the Files.pm
# that a consumer's own ExtUtils::Depends reads to find it.
#
# NO set_inc. What is recorded there is handed to every consumer, and this
# dist's own -I. and -Iinclude mean nothing in a consumer's directory. The one
# path a consumer needs is where the header was installed, and its
# ExtUtils::Depends works that out for itself.
my $pkg = ExtUtils::Depends->new('Crypt::Symmetric::Primitives');
$pkg->install('include/symprim_abi.h');
mkdir 'Install' unless -d 'Install';
$pkg->save_config('Install/Files.pm');

my %dep = $pkg->get_makefile_vars;
# It hands back an empty LIBS and an LDFROM that would take the place of
# MakeMaker's own, and an INC that this build sets for itself below.
delete @dep{qw(LIBS LDFROM INC)};
# Its PM map takes the place of the one MakeMaker would have found, so all
# that is under lib/ is put back by hand, the .pod with the .pm.
File::Find::find(sub {
    return unless -f && /\.(?:pm|pod)\z/;
    (my $rel = $File::Find::name) =~ s{^lib/}{};
    $dep{PM}{$File::Find::name} = "\$(INST_LIB)/$rel";
}, 'lib');

my %WriteMakefileArgs = (
    %dep,
    NAME             => 'Crypt::Symmetric::Primitives',
    AUTHOR           => ['LNATION <email@lnation.org>'],
    VERSION_FROM     => 'lib/Crypt/Symmetric/Primitives.pm',
    ABSTRACT_FROM    => 'lib/Crypt/Symmetric/Primitives.pm',
    LICENSE          => 'artistic_2',
    MIN_PERL_VERSION => '5.010',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '0',
        'ExtUtils::Depends'   => '0.404',
    },
    TEST_REQUIRES => {
        'Test::More'          => '0.88',
        'ExtUtils::Depends'   => '0.404',
    },
    PREREQ_PM => {
        'Ex::Op' => '0.03',
    },
    XS     => { 'Primitives.xs' => 'Primitives.c' },
    OBJECT => join(' ', 'Primitives$(OBJ_EXT)', @objects),
    INC    => '-I. -Iinclude',
    ($win_libs ? (LIBS => [$win_libs]) : ()),
    depend => {
        (@xs ? ('Primitives.c' => join(' ', @xs)) : ()),
        'Primitives$(OBJ_EXT)' => join(' ', @headers),
    },
    # On Windows, ExtUtils::Depends up to 0.8000 hands back a macro of its
    # own, INST_DYNAMIC_LIB, and adds a rule whose target it is. Without the
    # macro the rule has no target, and dmake stops at it.
    macro => { %{ $dep{macro} || {} }, TARFLAGS => "--format=ustar -c -v -f" },
    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', },
    # No glob of the dist's own name here: it would take the built tarball.
    # realclean removes the distribution directory by itself.
    clean => { FILES => join ' ', 'include/symprim/config.h', 'src/*$(OBJ_EXT)',
                        'ctest/symprim_ctest$(EXE_EXT)', 'Install' },
);

# Compatibility with old versions of ExtUtils::MakeMaker
unless (eval { ExtUtils::MakeMaker->VERSION('6.64'); 1 }) {
    my $test_requires = delete $WriteMakefileArgs{TEST_REQUIRES} || {};
    @{$WriteMakefileArgs{PREREQ_PM}}{keys %$test_requires} = values %$test_requires;
}

unless (eval { ExtUtils::MakeMaker->VERSION('6.55_03'); 1 }) {
    my $build_requires = delete $WriteMakefileArgs{BUILD_REQUIRES} || {};
    @{$WriteMakefileArgs{PREREQ_PM}}{keys %$build_requires} = values %$build_requires;
}

delete $WriteMakefileArgs{CONFIGURE_REQUIRES}
    unless eval { ExtUtils::MakeMaker->VERSION('6.52'); 1 };
delete $WriteMakefileArgs{MIN_PERL_VERSION}
    unless eval { ExtUtils::MakeMaker->VERSION('6.48'); 1 };
delete $WriteMakefileArgs{LICENSE}
    unless eval { ExtUtils::MakeMaker->VERSION('6.31'); 1 };

WriteMakefile(%WriteMakefileArgs);

sub MY::postamble {
    my $out = "SYMPRIM_HEADERS = @headers\n\n";
    for my $c (@src) {
        (my $o = $c) =~ s/\.c\z/\$(OBJ_EXT)/;
        $out .= "$o : $c \$(SYMPRIM_HEADERS)\n"
              . "\t\$(CCCMD) \$(CCCDLFLAGS) \$(DEFINE) $c -o $o\n\n";
    }
    # The engine with no perl at all: the plain compiler, no perl flags. FORCE,
    # because ctest is also a directory and make would call it up to date.
    $out .= "ctest : \$(SYMPRIM_HEADERS) FORCE\n"
          . "\t\$(CC) -Wall -Wextra -Iinclude -o ctest/symprim_ctest\$(EXE_EXT) "
          . "@src ctest/main.c $win_libs\n"
          . "\tctest/symprim_ctest\$(EXE_EXT)\n";
    return $out;
}
