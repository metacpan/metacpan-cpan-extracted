#!/usr/bin/env perl
use Test2::V0;
use Config;
use Capture::Tiny qw( capture_merged );
use ExtUtils::CBuilder;
use File::Spec;
use File::Temp qw( tempdir );

# A share install builds libssh 0.12, which needs OpenSSL 1.1.1. The alienfile
# checks the OpenSSL headers the compiler sees and, below that floor, reports
# the system unsupported before anything is built. CPATH puts stand-in headers
# in front of the system's; gcc and clang read it, other compilers do not.
skip_all 'stand-in OpenSSL headers need a gcc-compatible compiler (CPATH)'
    unless $Config{gccversion};
skip_all 'no C compiler' unless ExtUtils::CBuilder->new( quiet => 1 )->have_compiler;

sub probe_with {
    my ($number) = @_;
    my $include = tempdir( CLEANUP => 1 );
    mkdir File::Spec->catdir( $include, 'openssl' ) or die "mkdir: $!";
    open my $fh, '>', File::Spec->catfile( $include, 'openssl', 'opensslv.h' ) or die "open: $!";
    print {$fh} "#define OPENSSL_VERSION_NUMBER $number\n";
    close $fh or die "close: $!";

    local $ENV{CPATH}              = $include;
    local $ENV{ALIEN_INSTALL_TYPE} = 'share';
    local $ENV{PERL5LIB}           = join $Config{path_sep}, @INC;
    my $root = tempdir( CLEANUP => 1 );
    my $exit;
    my $out = capture_merged {
        system $^X, '-MAlien::Build', '-e',
              'my $build = Alien::Build->load(q{alienfile}, root => $ARGV[0]);'
            . ' $build->load_requires(q{configure});'
            . ' print q{install type: }, $build->probe, qq{\n};',
            $root;
        $exit = $?;
    };
    # Shown on failure only, and not in the words a smoker reads as an
    # unsupported platform: that would turn a failing test into NA.
    ( my $shown = $out ) =~ s/OS unsupported/unsupported (OS)/g;
    return ( $out, $exit, $shown );
}

for my $old (
    [ '0x100010bfL', '1.0.1k, Debian 8' ],
    [ '0x1010009fL', '1.1.0i, Strawberry Perl 5.26' ],
) {
    my ( $out, $exit, $shown ) = probe_with( $old->[0] );
    is $exit, 0, "OpenSSL $old->[1]: configure stops with exit 0" or diag $shown;
    ok $out =~ /^OS unsupported: .*OpenSSL 1\.1\.1/m, "OpenSSL $old->[1]: the system is reported unsupported"
        or diag $shown;
    ok $out !~ /install type:/, "OpenSSL $old->[1]: no install type is chosen" or diag $shown;
}

for my $new (
    [ '0x1010107fL', '1.1.1g' ],
    [ '0x30000000L', '3.0.0' ],
) {
    my ( $out, $exit, $shown ) = probe_with( $new->[0] );
    is $exit, 0, "OpenSSL $new->[1]: the probe runs through" or diag $shown;
    ok $out =~ /^install type: share$/m, "OpenSSL $new->[1]: the share install goes ahead" or diag $shown;
    ok $out !~ /OS unsupported/, "OpenSSL $new->[1]: the system is not reported unsupported" or diag $shown;
}

done_testing;
