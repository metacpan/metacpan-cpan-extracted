use 5.014;
use strict;
use warnings;
use ExtUtils::MakeMaker;
use ExtUtils::CBuilder;
use File::Spec;
use File::Temp qw(tempdir);

sub pkg_config {
    my ($option) = @_;
    my $null = File::Spec->devnull;
    my $out = `pkg-config $option icu-i18n icu-uc 2>$null`;
    return undef if !defined $out || $? != 0;
    chomp $out;
    return $out;
}

my $cflags = $ENV{ICU_CFLAGS} // pkg_config('--cflags') // '';
my $libs   = $ENV{ICU_LIBS}   // pkg_config('--libs')   // '-licui18n -licuuc';

# compile and link a tiny program before claiming that ICU is usable
sub have_icu {
    my $dir = tempdir(CLEANUP => 1);
    my $src = File::Spec->catfile($dir, 'icutest.c');
    open my $fh, '>', $src or die "cannot write $src: $!";
    print {$fh} <<'C';
#include <unicode/ucal.h>
#include <unicode/udat.h>
int main(void) {
    UErrorCode status = U_ZERO_ERROR;
    UDateFormat *df = udat_open(UDAT_NONE, UDAT_MEDIUM, "en_US", 0, -1, 0, 0, &status);
    udat_close(df);
    return ucal_countAvailable() > 0 ? 0 : 1;
}
C
    close $fh or die "cannot close $src: $!";

    return eval {
        my $cc  = ExtUtils::CBuilder->new(quiet => 1);
        my $obj = $cc->compile(source => $src, extra_compiler_flags => $cflags);
        $cc->link_executable(
            objects            => $obj,
            extra_linker_flags => $libs,
            exe_file           => File::Spec->catfile($dir, 'icutest'),
        );
        1;
    };
}

unless (have_icu()) {
    # "OS unsupported" makes CPAN testers report NA instead of a failure
    warn "OS unsupported: ICU library or headers not found\n";
    exit 0;
}

WriteMakefile(
    NAME               => 'Time::ToHash',
    VERSION_FROM       => 'lib/Time/ToHash.pm',
    ABSTRACT_FROM      => 'lib/Time/ToHash.pm',
    AUTHOR             => 'Milan Chrobok <mc@radiopiloten.de>',
    LICENSE            => 'gpl_3',
    MIN_PERL_VERSION   => '5.014',
    CONFIGURE_REQUIRES => { 'ExtUtils::MakeMaker' => 0, 'ExtUtils::CBuilder' => 0 },
    TEST_REQUIRES      => { 'Test::More' => 0 },
    INC                => $cflags,
    LIBS               => [$libs],
);
