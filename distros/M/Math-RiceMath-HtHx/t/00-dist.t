package main;

use 5.020;
use strict;
use warnings;
use autodie;
use English            qw(-no_match_vars);
use File::Find         qw(find);
use ExtUtils::Manifest qw(maniread);
use File::Spec;
use FindBin qw($RealBin);
use Test2::V0;
use version              ();
use Math::RiceMath::HtHx ();

pass('module loads');

my $dist          = File::Spec->rel2abs( File::Spec->catdir( $RealBin, '..' ) );
my $manifest_path = File::Spec->catfile( $dist, 'MANIFEST' );
my @manifest      = keys %{ maniread($manifest_path) };
my $metadata      = qr/\A(?:MY)?META[.](?:yml|json)\z/x;
@manifest = grep { !/$metadata/x } @manifest;

my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $relative = File::Spec->abs2rel( $File::Find::name, $dist );
            return if $relative =~ $metadata;
            return if $relative =~ m{\Ablib[/\\]}x;
            return if $relative =~ /\A(?:Makefile(?:[.]old)?|pm_to_blib)\z/x;
            push @files, join q{/}, File::Spec->splitdir($relative);
            return;
        },
    },
    $dist
);
is( [ sort @manifest ], [ sort @files ], 'MANIFEST lists every dist file exactly once' );
for my $file (@manifest) {
    ok( -f File::Spec->catfile( $dist, $file ), "MANIFEST entry exists: $file" );
}

my $cargo_path = File::Spec->catfile( $dist, '..', 'Cargo.toml' );
ok( version::is_strict($Math::RiceMath::HtHx::VERSION), 'strict CPAN version' );
if ( -f $cargo_path ) {
    open my $cargo_file, '<', $cargo_path;
    my $cargo = do { local $INPUT_RECORD_SEPARATOR = undef; <$cargo_file> };
    close $cargo_file;
    my ($version) = $cargo =~ /^version\s*=\s*"([^"]+)"/msx;
    ok( defined $version, 'Cargo package has a version' );
    my $perl_version = $Math::RiceMath::HtHx::VERSION;
    $perl_version =~ s/\Av//x;
    is( $perl_version, $version, 'Perl version equals Cargo version' );

}

# Given the CPAN workflow, when read, then it publishes safely.
# This block runs only in the repository checkout, not in the unpacked tarball.
my $repo_root = File::Spec->catdir( $dist, '..' );
if ( -e File::Spec->catfile( $repo_root, '.git' ) ) {
    my $workflow_path = File::Spec->catfile( $repo_root, '.github', 'workflows', 'cpan.yml' );
    ok( -f $workflow_path, 'CPAN workflow exists' );
    open my $workflow_file, '<', $workflow_path;
    my $workflow = do { local $INPUT_RECORD_SEPARATOR = undef; <$workflow_file> };
    close $workflow_file;
    like(
        $workflow,
        qr/^permissions:\n\x20\x20contents:\x20read\n/msx,
        'top-level permissions are read only'
    );
    like(
        $workflow,
        qr/^\s+tags:\x20\['v\*',\x20'perl-v\*'\]\n/msx,
        'triggers on v* and perl-v* tags'
    );
    like( $workflow, qr/^\x20\x20workflow_dispatch:\n/msx, 'triggers on workflow_dispatch' );
    like( $workflow, qr/ricemath-ht-hx-capi/msx,           'builds the C library' );
    like( $workflow, qr/make\x20distcheck/msx, 'checks the manifest before the tarball' );
    like( $workflow, qr/RICEMATH_HT_HX_LIB/msx,
        'tests the unpacked tarball against the C library' );
    like(
        $workflow,
        qr{fastapi[.]metacpan[.]org/v1/release/Math-RiceMath-HtHx-}msx,
        'checks MetaCPAN for duplicates'
    );
    like( $workflow, qr/environment:\x20cpan\n/msx,              'publish uses environment cpan' );
    like( $workflow, qr/cpan-upload\x20-u\x20"\$PAUSE_USER"/msx, 'publish uses cpan-upload' );
    my $publish_if = qr/if:\x20github[.]event_name\x20==\x20'push'/msx;
    my $tag_v      = qr/startsWith\(github[.]ref,\x20'refs\/tags\/v'\)/msx;
    my $tag_perl_v = qr/startsWith\(github[.]ref,\x20'refs\/tags\/perl-v'\)/msx;
    like( $workflow, $publish_if, 'publish runs only on push events' );
    like( $workflow, $tag_v,      'publish runs on v* tag pushes' );
    like( $workflow, $tag_perl_v, 'publish runs on perl-v* tag pushes' );
}

done_testing;

1;
