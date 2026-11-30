use 5.010;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::Depends;
use Config;
use File::Find ();
use File::Spec;
use File::Temp ();

my @src     = sort glob('src/*.c');
my @objects = map { (my $o = $_) =~ s/\.c\z/\$(OBJ_EXT)/; $o } @src;
my @headers = ('include/imgpix/config.h', 'include/imgpix_abi.h',
               grep { $_ ne 'include/imgpix/config.h' } sort glob('include/imgpix/*.h'));
my @xs      = sort glob('xs/*.xs');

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
    $have{FSTAT} = probe('fstat', <<'C');
#include <sys/types.h>
#include <sys/stat.h>
#include <stdio.h>
int main(void) { struct stat s; return stat(".", &s) != 0 || fstat(fileno(stdin), &s) != 0 || S_ISREG(s.st_mode) > 1 || S_ISDIR(s.st_mode) > 1; }
C
}

{
    my $path = 'include/imgpix/config.h';
    open my $fh, '>', $path or die "cannot write $path: $!";
    print {$fh} "/* Written by Makefile.PL. Do not edit. */\n";
    print {$fh} "#ifndef IMGPIX_CONFIG_H\n#define IMGPIX_CONFIG_H\n";
    print {$fh} "#define IMGPIX_HAVE_$_ 1\n" for grep { $have{$_} } sort keys %have;
    print {$fh} "#endif\n";
    close $fh;
}

my $pkg = ExtUtils::Depends->new('Image::Pixels');
$pkg->install('include/imgpix_abi.h');
mkdir 'Install' unless -d 'Install';
$pkg->save_config('Install/Files.pm');

my %dep = $pkg->get_makefile_vars;
delete @dep{qw(LIBS LDFROM INC)};
File::Find::find(sub {
    return unless -f && /\.(?:pm|pod)\z/;
    (my $rel = $File::Find::name) =~ s{^lib/}{};
    $dep{PM}{$File::Find::name} = "\$(INST_LIB)/$rel";
}, 'lib');

my %WriteMakefileArgs = (
    %dep,
    NAME             => 'Image::Pixels',
    AUTHOR           => ['LNATION <email@lnation.org>'],
    VERSION_FROM     => 'lib/Image/Pixels.pm',
    ABSTRACT_FROM    => 'lib/Image/Pixels.pm',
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
    XS     => { 'Pixels.xs' => 'Pixels.c' },
    OBJECT => join(' ', 'Pixels$(OBJ_EXT)', @objects),
    INC    => '-I. -Iinclude',
    depend => {
        (@xs ? ('Pixels.c' => join(' ', @xs)) : ()),
        'Pixels$(OBJ_EXT)' => join(' ', @headers),
    },
    # On Windows, ExtUtils::Depends up to 0.8000 hands back a macro of its
    # own, INST_DYNAMIC_LIB, and writes a rule that names it. Without the
    # macro the rule has no target, and dmake stops at it.
    macro => { %{ $dep{macro} || {} }, TARFLAGS => "--format=ustar -c -v -f" },
    dist  => { COMPRESS => 'gzip -9f', SUFFIX => 'gz', },
    # No glob of the dist's own name here: it would take a built tarball with
    # it. `make realclean` removes the directory that `make distdir` makes.
    clean => { FILES => join ' ', 'include/imgpix/config.h', 'src/*$(OBJ_EXT)',
                        'ctest/imgpix_ctest$(EXE_EXT)', 'Install', 't/abi-build-*' },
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
    my $out = "IMGPIX_HEADERS = @headers\n\n";
    for my $c (@src) {
        (my $o = $c) =~ s/\.c\z/\$(OBJ_EXT)/;
        $out .= "$o : $c \$(IMGPIX_HEADERS)\n"
              . "\t\$(CCCMD) \$(CCCDLFLAGS) \$(DEFINE) $c -o $o\n\n";
    }
    # The engine with no perl at all: the plain compiler, no perl flags. FORCE,
    # because ctest is also a directory and make would call it up to date.
    $out .= "ctest : \$(IMGPIX_HEADERS) FORCE\n"
          . "\t\$(CC) -Wall -Wextra -Iinclude -o ctest/imgpix_ctest\$(EXE_EXT) "
          . "@src ctest/main.c\n"
          . "\tctest/imgpix_ctest\$(EXE_EXT)\n";
    return $out;
}
