package main;

use strict;
use warnings;

use English    qw( -no_match_vars );
use Carp       qw(croak);
use File::Find qw(find);
use File::Spec;
use FindBin qw($Bin);
use version ();

# Load test-only dependencies at runtime so perl -c also works without them.
require Test2::V0;
Test2::V0->import;

my $dist = File::Spec->catdir( $Bin, q{..} );

# Given the distribution, when loaded, then its namespace is available.
require Math::RiceMath::Ode;
ok( Math::RiceMath::Ode->can('VERSION'), 'module loads' );

# Given MANIFEST, when compared with disk, then both sets of files agree.
open my $manifest_fh, '<', File::Spec->catfile( $dist, 'MANIFEST' )
    or croak "Cannot read MANIFEST: $OS_ERROR";
my @manifest = <$manifest_fh>;
close $manifest_fh or croak "Cannot close MANIFEST: $OS_ERROR";
chomp @manifest;
@manifest = grep { !m{\A(?:META[.](?:yml|json)|MYMETA[.].*)(?:\s|\z)}msx } @manifest;
my $generated_names = qr{/(?:META[.](?:yml|json)|MYMETA[.].*)\z}msx;
my $build_names     = qr{/(?:Makefile|pm_to_blib)\z|/blib/}msx;
my $generated       = qr{(?:$generated_names|$build_names)}msx;
my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            return if $File::Find::name =~ $generated;
            push @files, File::Spec->abs2rel( $File::Find::name, $dist );
        },
    },
    $dist
);
is( [ sort @manifest ], [ sort @files ], 'MANIFEST lists every distribution file exactly once' );
for my $file (@manifest) {
    ok( -f File::Spec->catfile( $dist, $file ), "$file exists" );
}

# Given Cargo.toml, when reading its package version, then Perl has the same version.
my $cargo_file = File::Spec->catfile( $dist, q{..}, 'Cargo.toml' );
if ( -f $cargo_file ) {
    open my $cargo_fh, '<', $cargo_file or croak "Cannot read Cargo.toml: $OS_ERROR";
    my $cargo = do { local $INPUT_RECORD_SEPARATOR = undef; <$cargo_fh> };
    close $cargo_fh or croak "Cannot close Cargo.toml: $OS_ERROR";
    my ($version) = $cargo =~ /^version\s*=\s*"([^"]+)"/msx;
    ok( defined $version, 'Cargo package version exists' );
    ( my $perl_version = $Math::RiceMath::Ode::VERSION ) =~ s/\Av//msx;
    is( $perl_version, $version, 'Perl version equals Cargo version' );
}
ok( version::is_strict($Math::RiceMath::Ode::VERSION), 'version is strict' );
is( scalar @Math::RiceMath::Ode::EXPORT_OK,
    60, 'export list has the 30 functions and their f32 twins' );

# Given the workflow file, when inspected, then CPAN upload is limited to tagged releases.
my $root = File::Spec->catdir( $dist, File::Spec->updir );
if ( -e File::Spec->catfile( $root, '.git' ) ) {
    my $workflow = File::Spec->catfile( $root, '.github', 'workflows', 'cpan.yml' );
    ok( -f $workflow, 'CPAN workflow exists' );
    if ( -f $workflow ) {
        open my $workflow_fh, '<', $workflow or croak "Cannot read CPAN workflow: $OS_ERROR";
        my $workflow_text = do { local $INPUT_RECORD_SEPARATOR = undef; <$workflow_fh> };
        close $workflow_fh or croak "Cannot close CPAN workflow: $OS_ERROR";
        like( $workflow_text, qr/\bv[*]/msx,      'workflow triggers on v* tags' );
        like( $workflow_text, qr/\bperl-v[*]/msx, 'workflow triggers on perl-v* tags' );
        like( $workflow_text, qr/^[ ]{2}workflow_dispatch:/msx, 'workflow supports manual tests' );
        like( $workflow_text, qr/^\s+environment:\s*cpan\s*$/msx, 'publish uses cpan environment' );
        like(
            $workflow_text,
            qr/fastapi[.]metacpan[.]org\/v1\/release/msx,
            'publish checks MetaCPAN for an existing release'
        );
        ok( index( $workflow_text, q{startsWith(github.ref, 'refs/tags/v')} ) >= 0,
            'publish condition accepts version tags' );
        ok( index( $workflow_text, q{startsWith(github.ref, 'refs/tags/perl-v')} ) >= 0,
            'publish condition accepts Perl version tags' );
        my $publish_gate = index $workflow_text, q{if: github.event_name == 'push' &&};
        my $upload       = index $workflow_text, 'cpan-upload';
        ok( $publish_gate >= 0 && $upload > $publish_gate,
            'cpan-upload appears after the publish tag-push condition'
        );
        like( $workflow_text, qr/cpan-upload\s+-u/msx, 'workflow uploads with cpan-upload' );
    }
}

done_testing();

1;
