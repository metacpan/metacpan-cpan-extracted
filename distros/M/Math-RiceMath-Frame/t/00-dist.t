package main;

use 5.020;
use strict;
use warnings;
use autodie qw(open close);

use File::Find qw(find);
use File::Spec;
use version;
use FindBin qw($Bin);

BEGIN {
    if ( !eval { require Test2::V0; 1 } ) {
        print "1..0 # SKIP Test2::V0 is not installed\n";
        exit 0;
    }
    Test2::V0->import;
}

# Given the distribution, when its manifest is read, then it lists every file exactly once.
my $dist = File::Spec->catdir( $Bin, '..' );
open my $manifest, '<', File::Spec->catfile( $dist, 'MANIFEST' );
my @listed = <$manifest>;
chomp @listed;
@listed = map  { ( split /\s+/msx, $_ )[0] } @listed;
@listed = grep { !/\A(?:META|MYMETA)[.](?:yml|json)\z/msx } @listed;
close $manifest;
my @actual;
find(
    {   no_chdir => 1,
        wanted   => sub {
            my $rel = File::Spec->abs2rel( $File::Find::name, $dist );
            if ( -d $File::Find::name && $rel =~ /\A(?:blib|_build)\z/msx ) {
                $File::Find::prune = 1;
            }
            return if $rel =~ /\A(?:META|MYMETA)[.](?:yml|json)\z/msx;
            return if $rel =~ /\AMakefile(?:[.]old)?\z/msx;
            return if $rel eq 'pm_to_blib';
            if ( -f $File::Find::name ) {
                push @actual, File::Spec->abs2rel( $File::Find::name, $dist );
            }
            return;
        },
    },
    $dist
);
is( [ sort @listed ], [ sort @actual ], 'MANIFEST lists every distribution file exactly once' );
for my $file (@listed) {
    ok( -f File::Spec->catfile( $dist, $file ), "manifest entry exists: $file" );
}

# Given Cargo.toml, when the module loads, then the distribution version matches the crate.
require Math::RiceMath::Frame;
ok( version::is_strict($Math::RiceMath::Frame::VERSION), 'strict CPAN version' );
my $cargo_path = File::Spec->catfile( $dist, '..', 'Cargo.toml' );
if ( -f $cargo_path ) {
    open my $cargo, '<', $cargo_path;
    my ($version) = map { /^version\s*=\s*"([^"]+)"/msx ? $1 : () } <$cargo>;
    close $cargo;
    ok( defined $version, 'Cargo.toml declares a version' );
    my $perl_version = $Math::RiceMath::Frame::VERSION;
    $perl_version =~ s/\Av//msx;
    is( $perl_version, $version, 'Perl and Cargo versions match' );
}
is( scalar @Math::RiceMath::Frame::EXPORT_OK,
    104, 'part three, 3-D and inclined/band exports in both precisions' );

# Given the repository, when the CPAN workflow is read, then releases test before tag-only upload.
my $root = File::Spec->catdir( $dist, '..' );
if ( -e File::Spec->catfile( $root, '.git' ) ) {
    my $workflow = File::Spec->catfile( $root, '.github', 'workflows', 'cpan.yml' );
    ok( -f $workflow, 'CPAN workflow exists' );
    open my $workflow_handle, '<', $workflow;
    my $workflow_text = do { local $/ = undef; <$workflow_handle> };
    close $workflow_handle;
    like( $workflow_text, qr/['"]v\*['"]/msx,               'workflow triggers on v tags' );
    like( $workflow_text, qr/['"]perl-v\*['"]/msx,          'workflow triggers on perl-v tags' );
    like( $workflow_text, qr/^\s*workflow_dispatch\s*:/msx, 'workflow supports manual runs' );
    ok( index( $workflow_text, 'cargo build --locked --release -p ricemath-frame-capi' ) >= 0,
        'workflow builds the C library' );
    ok( index( $workflow_text, 'tar -xzf "$tarball" -C "$unpack"' ) >= 0,
        'workflow unpacks the distribution tarball' );
    ok( index( $workflow_text,
            'RICEMATH_FRAME_LIB="$GITHUB_WORKSPACE/target/release/libricemath_frame_capi.so" make test'
        ) >= 0,
        'workflow tests the unpacked tarball against the built C library'
    );
    like( $workflow_text, qr/^\s*environment:\s*cpan\s*$/msx, 'publish uses the cpan environment' );
    like(
        $workflow_text,
        qr/fastapi[.]metacpan[.]org/msx,
        'workflow checks MetaCPAN for duplicates'
    );
    like(
        $workflow_text,
        qr/github[.]event_name\s+==\s+'push'/msx,
        'publish checks for push events'
    );
    like(
        $workflow_text,
        qr/refs\/tags\/v.*refs\/tags\/perl-v/msx,
        'publish accepts only version tag refs'
    );
    like(
        $workflow_text,
        qr/^\s*run:.*cpan-upload.*PAUSE_USER.*PAUSE_PASSWORD/msx,
        'workflow uploads the tarball with cpan-upload'
    );
}
done_testing;

1;
