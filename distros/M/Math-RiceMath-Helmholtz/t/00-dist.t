package main;

use strict;
use warnings;

use Carp qw(croak);
use Test2::V0;
use File::Find ();
use File::Spec ();
use FindBin    ();

# The test runs from the repository root (prove -I perl/lib -r perl/t) or from perl/.
my $perl_dir = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );
my $root     = File::Spec->catdir( $perl_dir,     File::Spec->updir );

# Every file of perl/, as a path relative to perl/ with forward slashes.
my @files;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $_;
            my $rel = File::Spec->abs2rel( $_, $perl_dir );
            $rel =~ s{\\}{/}gxms;
            return if $rel =~ m{\A blib/}xms;
            return if $rel =~ /\A (?:Makefile|pm_to_blib) \z/xms;
            return if $rel =~ /\A (?:MY)?META \. (?:yml|json) \z/xms;
            push @files, $rel;
            return;
        },
    },
    $perl_dir,
);
@files = sort @files;

my @manifest;
my $manifest_path = File::Spec->catfile( $perl_dir, 'MANIFEST' );
open my $fh, '<', $manifest_path or croak "cannot open $manifest_path: $!";
while ( my $line = <$fh> ) {
    chomp $line;
    next if $line !~ /\S/xms;
    my ($entry) = split /\s+/xms, $line;
    push @manifest, $entry;
}
close $fh or croak "cannot close $manifest_path: $!";
my %in_manifest = map { $_ => 1 } @manifest;

for my $file (@files) {
    ok( $in_manifest{$file}, "$file is in MANIFEST" );
}
for my $entry (@manifest) {
    ok( -f File::Spec->catfile( $perl_dir, $entry ), "MANIFEST line $entry exists" );
}

# $VERSION equals the version of Cargo.toml.
my $cargo = File::Spec->catfile( $root, 'Cargo.toml' );
require Math::RiceMath::Helmholtz;
if ( -f $cargo ) {
    open my $cfh, '<', $cargo or croak "cannot open $cargo: $!";
    my $cargo_version;
    while ( my $line = <$cfh> ) {
        if ( $line =~ /\A version \s* = \s* "([^"]+)"/xms ) {
            $cargo_version = $1;
            last;
        }
    }
    close $cfh or croak "cannot close $cargo: $!";
    my $version = $Math::RiceMath::Helmholtz::VERSION;
    $version =~ s/\A v//xms;
    is( $version, $cargo_version, 'VERSION equals Cargo.toml version' );
}
ok( Math::RiceMath::Helmholtz->can('import'), 'the module loads' );
is( scalar @Math::RiceMath::Helmholtz::EXPORT_OK, 74, 'EXPORT_OK has both precisions' );

# Given the CPAN workflow, when read, then it tests releases and publishes only pushed tags.
# This definition stays here because the workflow is repository-only and is not in the tarball.
my $cpan_yml = File::Spec->catfile( $root, '.github', 'workflows', 'cpan.yml' );
my $in_repo  = -e File::Spec->catfile( $root, '.git' );
SKIP: {
    skip 'repository checkout required', 10 if !$in_repo;
    ok( -f $cpan_yml, 'cpan workflow exists' );
    open my $yfh, '<', $cpan_yml or croak "cannot open $cpan_yml: $!";
    my $yml = do { local $/ = undef; <$yfh> };
    close $yfh or croak "cannot close $cpan_yml: $!";
    like(
        $yml,
        qr/^\s+tags:\s*\["v\*",\s*"perl-v\*"\]/xms,
        'workflow triggers on v* and perl-v* tags'
    );
    like( $yml, qr/^\s+workflow_dispatch:/xms, 'workflow has a manual trigger' );
    like( $yml, qr/environment:\s*cpan\b/xms,  'publish job uses environment cpan' );
    like(
        $yml,
        qr/fastapi\.metacpan\.org\/v1\/release/xms,
        'workflow checks MetaCPAN for duplicates'
    );
    like(
        $yml,
        qr/Math-RiceMath-Helmholtz-\$VERSION/xms,
        'MetaCPAN check uses the distribution version'
    );
    like( $yml, qr/github\.event_name\s*==\s*'push'/xms, 'upload is gated on tag pushes' );
    like( $yml, qr/refs\/tags\/perl-v/xms,               'publish condition includes perl-v tags' );
    like(
        $yml,
        qr/cpan-upload\s+-u\s+"\$PAUSE_USER"/xms,
        'upload uses cpan-upload with PAUSE_USER'
    );
    like( $yml, qr/cargo\s+build/xms,                          'workflow builds with cargo' );
    like( $yml, qr/ricemath-helmholtz-capi/xms,                'workflow builds the C library' );
    like( $yml, qr/needs:\s*test\b/xms,                        'publish waits for tests' );
    like( $yml, qr/if:\s*github\.event_name\s*==\s*'push'/xms, 'manual runs cannot publish' );
}

done_testing;

1;
