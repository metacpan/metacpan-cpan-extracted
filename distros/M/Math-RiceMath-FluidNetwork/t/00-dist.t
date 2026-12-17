package main;
use strict;
use warnings;
use Carp qw(croak);

use Test2::V0;
use ExtUtils::Manifest ();
use File::Find         ();
use File::Spec         ();
use FindBin            ();
use version            ();

my $perl_dir = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );
my $root_dir = File::Spec->catdir( $perl_dir,     File::Spec->updir );

# Every file of perl/ is in MANIFEST and every MANIFEST line exists.
my %listed = %{ ExtUtils::Manifest::maniread( File::Spec->catfile( $perl_dir, 'MANIFEST' ) ) };

my %found;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $rel = File::Spec->abs2rel( $File::Find::name, $perl_dir );
            $rel =~ s{\\}{/}gmsx;
            return if $rel =~ m{\.bak\z}msx;
            my $metadata  = qr/(?:META\.(?:yml|json)|MYMETA\.[^\/]+)/msx;
            my $makefiles = qr/(?:Makefile(?:\.old)?|pm_to_blib)/msx;
            return if $rel =~ m{\A(?:$metadata|$makefiles)\z}msx;
            return if $rel =~ m{\Ablib/}msx;
            $found{$rel} = 1;
        },
    },
    $perl_dir
);

for my $file ( sort keys %found ) {
    ok( exists $listed{$file}, "perl/$file is in MANIFEST" );
}
for my $file ( sort keys %listed ) {
    ok( -e File::Spec->catfile( $perl_dir, $file ), "MANIFEST line $file exists" );
}

# Given the CPAN workflow, when this test reads it, then publishing is tag-only and duplicate-safe.
if ( -e File::Spec->catfile( $root_dir, '.git' ) ) {
    my $workflow_path = File::Spec->catfile( $root_dir, '.github', 'workflows', 'cpan.yml' );
    ok( -f $workflow_path, 'CPAN workflow exists' );
    if ( -f $workflow_path ) {
        open my $workflow, '<', $workflow_path or croak "cpan.yml: $!";
        local $/ = undef;
        my $workflow_text = <$workflow>;
        close $workflow or croak "cpan.yml: $!";
        like(
            $workflow_text,
            qr/tags:\s*\['v\*',\s*'perl-v\*'\]/msx,
            'workflow triggers on both tag forms'
        );
        like(
            $workflow_text,
            qr/^\s*workflow_dispatch:\s*$/msx,
            'workflow supports manual test runs'
        );
        like( $workflow_text, qr/^\s*environment:\s*cpan\s*$/msx, 'publish uses cpan environment' );
        like(
            $workflow_text,
            qr/fastapi\.metacpan\.org.*?Math-RiceMath-FluidNetwork-/msx,
            'publish checks MetaCPAN for duplicates'
        );
        like(
            $workflow_text,
            qr/if:.*github\.event_name\s*==\s*'push'.*?cpan-upload/msx,
            'cpan-upload is restricted to tag pushes'
        );
    }
}

# $VERSION equals the version of Cargo.toml.
my $cargo = File::Spec->catfile( $root_dir, 'Cargo.toml' );
require Math::RiceMath::FluidNetwork;
ok( version::is_strict($Math::RiceMath::FluidNetwork::VERSION), 'strict CPAN version' );
if ( -f $cargo ) {
    open my $ch, '<', $cargo or croak "Cargo.toml: $!";
    my $cargo_version;
    while ( my $line = <$ch> ) {
        if ( $line =~ m{\Aversion\s*=\s*"([^"]+)"}msx ) {
            $cargo_version = $1;
            last;
        }
    }
    close $ch or croak "Cargo.toml: $!";
    ( my $perl_version = $Math::RiceMath::FluidNetwork::VERSION ) =~ s{\Av}{}msx;
    is( $perl_version, $cargo_version, 'VERSION equals Cargo.toml' );
}
done_testing;
1;
