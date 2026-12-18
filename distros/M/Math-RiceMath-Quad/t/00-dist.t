package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use version 0.9913;
use File::Find;
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
use RiceMathProbe;

my $root = File::Spec->catdir( $Bin, File::Spec->updir );

sub read_lines {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my @lines = <$fh>;
    close $fh or croak "close: $!";
    chomp @lines;
    return @lines;
}

my %on_disk;
find(
    {   wanted => sub {
            return if !-f $_;
            my $rel = File::Spec->abs2rel( $File::Find::name, $root );
            $rel =~ s{\\}{/}gmsx;
            $on_disk{$rel} = 1;
        },
        no_chdir => 1,
    },
    $root
);
delete $on_disk{$_} for grep {
    my $path = $_;
           $path =~ m{\Ablib(?:/|\z)}msx
        || $path eq 'pm_to_blib'
        || $path eq 'Makefile'
        || index( $path, 'MYMETA' ) == 0
        || $path =~ m{\AMETA[.](?:yml|json)\z}msx
        || $path =~ m{[.]tdy\z}msx;
} keys %on_disk;

my @manifest = map { ( split /\s+/msx )[0] }
    grep {m{\S}msx} read_lines( File::Spec->catfile( $root, 'MANIFEST' ) );
my %listed = map { ( $_ => 1 ) } grep { !m{\AMETA[.](?:yml|json)\z}msx } @manifest;

is( [ sort keys %on_disk ], [ sort keys %listed ], 'MANIFEST lists exactly the files of perl/' );
ok( -f File::Spec->catfile( $root, $_ ), "MANIFEST line exists: $_" )
    for sort keys %listed;

my $cargo        = File::Spec->catfile( $root, File::Spec->updir, 'Cargo.toml' );
my $platypus_why = RiceMathProbe::missing_platypus();
SKIP: {
    skip( $platypus_why, 3 ) if $platypus_why;
    require Math::RiceMath::Quad;
    if ( -f $cargo ) {
        my ($cargo_version) = grep {defined}
            map { m{^version\s*=\s*"([^"]+)"}msx ? $1 : undef } read_lines($cargo);
        ( my $perl_version = $Math::RiceMath::Quad::VERSION ) =~ s{\Av}{}msx;
        is( $perl_version, $cargo_version, 'VERSION equals Cargo.toml version' );
    }
    ok( version::is_strict($Math::RiceMath::Quad::VERSION), 'VERSION is strict' );
    ok( Math::RiceMath::Quad->can('import'),                'module loads' );
}

# The CPAN workflow lives in the repository, outside perl/. Skip it in the standalone tarball.
my $workflow = File::Spec->catfile( $root, File::Spec->updir,
    File::Spec->catdir(qw(.github workflows)), 'cpan.yml' );
if ( -f $workflow ) {
    my $yaml = join "\n", read_lines($workflow);
    ok( $yaml =~ m{^\s*tags:\s*\["v\*",\s*"perl-v\*"\]}msx,
        'cpan.yml pushes on v* and perl-v* tags'
    );
    ok( $yaml =~ m{^\s*workflow_dispatch:}msx, 'cpan.yml has a workflow_dispatch trigger' );
    ok( index( $yaml, 'cargo build --locked --release -p ricemath-quad-capi' ) >= 0,
        'cpan.yml builds ricemath-quad-capi' );
    ok( $yaml =~ m{tar\s+-xzf}msx && $yaml =~ m{make\s+test}msx,
        'cpan.yml tests the unpacked tarball' );
    ok( $yaml =~ m{fastapi\.metacpan\.org/v1/release/Math-RiceMath-Quad-}msx,
        'cpan.yml checks MetaCPAN for a duplicate release' );
    ok( index( $yaml,
            q{if: ${{ github.event_name == 'push' && (startsWith(github.ref, 'refs/tags/v') || startsWith(github.ref, 'refs/tags/perl-v')) }}}
        ) >= 0,
        'cpan.yml publish condition accepts only v* and perl-v* tag pushes'
    );
    ok( index( $yaml, q{if [ "$code" = "200" ]; then} ) >= 0
            && index( $yaml, 'exit 0' ) >= 0
            && index( $yaml, q{if [ "$code" != "404" ]; then} ) >= 0
            && index( $yaml, 'exit 1' ) >= 0,
        'cpan.yml skips existing releases and fails on unexpected MetaCPAN responses'
    );
    ok( $yaml =~ m{environment:\s*cpan}msx, 'cpan.yml runs the upload in environment cpan' );
    ok( $yaml =~ m{cpan-upload\s+-u\s+"\$PAUSE_USER"\s+-p\s+"\$PAUSE_PASSWORD"}msx,
        'cpan.yml uploads with cpan-upload and the PAUSE secrets' );
    ok( $yaml =~ m{if:\s*\$\{\{\s*github\.event_name\s*==\s*'push'\s*&&}msx,
        'cpan.yml gates the publish job on a tag push' );
    my ($publish) = $yaml =~ m{^[ ]{2}publish:\n(.*)\z}msx;
    ok( defined $publish && $publish =~ m{cpan-upload}msx, 'cpan-upload sits in the publish job' );
    ok( defined $publish && $publish =~ m{^[ ]{4}if:.*github\.event_name\s*==\s*'push'}msx,
        'cpan-upload is restricted to tag push events' );
    ok( $yaml =~ m{^[ ]{2}test:.*?^[ ]{2}publish:}msx,
        'workflow has separate test and publish jobs'
    );
}

done_testing;

1;
