package main;

use strict;
use warnings;
use Carp               qw(croak);
use ExtUtils::Manifest qw(maniread);
use Test2::V0;
use File::Find;
use version 0.9913;
use File::Spec;
use FindBin qw($Bin);

my $root = File::Spec->catdir( $Bin, File::Spec->updir );

my %on_disk;
my $metadata = qr{ (?: META[.](?:yml|json) | MYMETA[.].* ) }xms;
my $build    = qr{ (?: Makefile(?:[.]old)? | pm_to_blib | blib/ .* ) }xms;
my $archive  = qr{ (?: MANIFEST[.]bak | [^/]* [.]tar[.]gz ) }xms;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $File::Find::name;
            my $rel = File::Spec->abs2rel( $File::Find::name, $root );
            $rel =~ s{\\}{/}gxms;

            # Files that make and the dist step generate are not part of the manifest.
            return if $rel =~ m{\A (?: $metadata | $build | $archive ) \z}xms;
            $on_disk{$rel} = 1;
        },
    },
    $root,
);

my %listed = %{ maniread( File::Spec->catfile( $root, 'MANIFEST' ) ) };

for my $f ( sort keys %on_disk ) {
    ok( exists $listed{$f}, "$f is in MANIFEST" );
}
for my $f ( sort keys %listed ) {
    ok( -f File::Spec->catfile( $root, $f ), "$f exists" );
}

ok( lives { require Math::RiceMath::FluidFriction; 1 },          'module loads' );
ok( version::is_strict($Math::RiceMath::FluidFriction::VERSION), 'VERSION is a strict version' );

# The Cargo.toml file exists only in a repository checkout.
my $cargo = File::Spec->catfile( $root, File::Spec->updir, 'Cargo.toml' );
if ( -f $cargo ) {
    open my $cg, '<', $cargo or croak "Cargo.toml: $!";
    my $cargo_version;
    while ( my $line = <$cg> ) {
        if ( $line =~ m{\A version \s* = \s* "([^"]+)"}xms ) {
            $cargo_version = $1;
            last;
        }
    }
    close $cg or croak "Cargo.toml: $!";
    my $perl_version = $Math::RiceMath::FluidFriction::VERSION;
    $perl_version =~ s/\A v//xms;
    is( $perl_version, $cargo_version, 'VERSION equals Cargo.toml' );
}

# The CPAN publish workflow exists only in a repository checkout.
my $workflow = File::Spec->catfile( $root, File::Spec->updir, '.github', 'workflows', 'cpan.yml' );
if ( -f $workflow ) {
    open my $wf, '<', $workflow or croak "cpan.yml: $!";
    local $/ = undef;
    my $yml = <$wf>;
    close $wf or croak "cpan.yml: $!";
    like(
        $yml,
        qr{^\s*tags:\s*\[\s*"v\*",\s*"perl-v\*"\s*\]}xms,
        'cpan.yml triggers on v* and perl-v* tags'
    );
    like( $yml, qr{^\s*workflow_dispatch:}xms, 'cpan.yml has workflow_dispatch' );
    like( $yml, qr{environment:\s*cpan}xms,    'cpan.yml publish uses environment cpan' );
    like(
        $yml,
        qr{fastapi\.metacpan\.org/v1/release/}xms,
        'cpan.yml checks MetaCPAN for duplicates'
    );
    like( $yml, qr{cpan-upload}xms,                  'cpan.yml uploads with cpan-upload' );
    like( $yml, qr{ricemath-fluid-friction-capi}xms, 'cpan.yml builds the C library' );
    like( $yml, qr{startsWith\(github[.]ref,\s*'refs/tags/v'\)}xms, 'cpan.yml gates v* tags' );
    like(
        $yml,
        qr{startsWith\(github[.]ref,\s*'refs/tags/perl-v'\)}xms,
        'cpan.yml gates perl-v* tags'
    );
    like( $yml, qr{event_name\s*==\s*'push'}xms, 'cpan.yml gates publish on push events' );
}

done_testing;

1;
