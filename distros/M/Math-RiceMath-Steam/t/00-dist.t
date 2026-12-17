package main;

use strict;
use warnings;

use Test2::V0;
use File::Find ();
use File::Spec ();
use Carp       qw(croak);
use version    ();

# The test runs from the repository root (prove perl/t) or from perl/ (make test).
my $perl_dir = -f 'perl/MANIFEST' ? 'perl'       : '.';
my $cargo    = -f 'Cargo.toml'    ? 'Cargo.toml' : File::Spec->catfile( '..', 'Cargo.toml' );

my %listed;
open my $mh, '<', "$perl_dir/MANIFEST" or croak "MANIFEST: $!";
while ( my $line = <$mh> ) {
    chomp $line;
    next if $line eq q{};
    my ($name) = split /\s+/xms, $line;
    $listed{$name} = 1;
}
close $mh or croak "MANIFEST: $!";

my %found;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $_;
            return if $_ =~ m{/(?:META[.](?:yml|json)|MYMETA[.][^/]+)\z}xms;
            return if $_ =~ m{/(?:Makefile(?:[.]old)?|pm_to_blib)\z}xms;
            return if $_ =~ m{/blib/}xms;
            my $rel = File::Spec->abs2rel( $_, $perl_dir );
            $rel =~ s{\\}{/}gxms;
            $found{$rel} = 1;
        },
    },
    $perl_dir
);

ok( -f "$perl_dir/$_", "MANIFEST line exists: $_" ) for sort keys %listed;

ok( $listed{$_}, "file is in MANIFEST: $_" ) for sort keys %found;

my $cargo_version;
if ( -f $cargo ) {
    open my $ch, '<', $cargo or croak "Cargo.toml: $!";
    while ( my $line = <$ch> ) {
        if ( $line =~ m{\A version \s* = \s* "([^"]+)"}xms ) { $cargo_version = $1; last; }
    }
    close $ch or croak "Cargo.toml: $!";
}

require Math::RiceMath::Steam;
ok( version::is_strict($Math::RiceMath::Steam::VERSION), 'VERSION is a strict CPAN version' );
if ( defined $cargo_version ) {
    ( my $plain = $Math::RiceMath::Steam::VERSION ) =~ s/\A v//xms;
    is( $plain, $cargo_version, 'VERSION equals Cargo.toml version' );
}
ok( Math::RiceMath::Steam->can('import'), 'the module loads' );

# The CPAN workflow lives at the repository root. This check runs only in a checkout.
sub check_cpan_workflow {
SKIP: {
        my $wf
            = -f '.github/workflows/cpan.yml'    ? '.github/workflows/cpan.yml'
            : -f '../.github/workflows/cpan.yml' ? '../.github/workflows/cpan.yml'
            :                                      undef;
        skip 'no repository checkout around the dist', 12 if !defined $wf;
        open my $wh, '<', $wf or croak "cpan.yml: $!";
        my $yml = do { local $/ = undef; <$wh> };
        close $wh or croak "cpan.yml: $!";
        ok( 1, 'cpan.yml exists' );
        like(
            $yml,
            qr{tags:\s*\[\s*"v\*",\s*"perl-v\*"\s*\]}xms,
            'cpan.yml triggers on v* and perl-v* tags'
        );
        like( $yml, qr{workflow_dispatch}xms,   'cpan.yml has a workflow_dispatch trigger' );
        like( $yml, qr{environment:\s*cpan}xms, 'publish job uses environment cpan' );
        like(
            $yml,
            qr{fastapi\.metacpan\.org/v1/release/}xms,
            'publish job checks MetaCPAN for duplicates'
        );
        like( $yml, qr{cpan-upload}xms,                      'cpan.yml runs cpan-upload' );
        like( $yml, qr{github\.event_name\s*==\s*'push'}xms, 'publish requires a push event' );
        like( $yml, qr{refs/tags/v}xms,                      'publish permits v tags' );
        like( $yml, qr{refs/tags/perl-v}xms,                 'publish permits perl-v tags' );
        like( $yml, qr{\|\|}xms,                             'publish permits either tag prefix' );
        like( $yml, qr{RICEMATH_STEAM_LIB}xms, 'tarball test uses RICEMATH_STEAM_LIB' );
        ok( index( $yml, 'cargo build --locked --release -p ricemath-steam-capi' ) >= 0,
            'workflow builds the C library' );
        ok( index( $yml, 'tar -xzf perl/Math-RiceMath-Steam-*.tar.gz' ) >= 0,
            'workflow tests an unpacked distribution tarball' );
    }
    return;
}

check_cpan_workflow();

done_testing;

1;
