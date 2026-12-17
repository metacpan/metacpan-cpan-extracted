#!/usr/bin/env perl

use strict;
use warnings;

use Carp               qw(croak);
use File::Find         qw(find);
use ExtUtils::Manifest qw(maniread);
use FindBin            qw($RealBin);

# Load at runtime so perl -c also works when the optional test dependency is absent.
require Test2::V0;
Test2::V0->import();

require Math::RiceMath::ArchGeom;
pass('module loads');

my $dist     = "$RealBin/..";
my $metadata = qr/(?:META\.(?:yml|json)|MYMETA\.[^\/]+)/xms;
my @manifest = grep { !/\A$metadata\z/xms } keys %{ maniread("$dist/MANIFEST") };
my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $name = $File::Find::name;
            $name =~ s{\A\Q$dist/\E}{}xms;
            return if $name =~ m{\A(?:blib/|Math-RiceMath-ArchGeom-[^/]+/)}xms;
            my $build   = qr/(?:Makefile(?:\.old)?|pm_to_blib)/xms;
            my $archive = qr/Math-RiceMath-ArchGeom-[^\/]+\.tar\.gz/xms;
            return if $name =~ /\A(?:$metadata|$build|$archive)\z/xms;
            push @files, $name;
            return;
        },
    },
    $dist,
);
is( [ sort @manifest ], [ sort @files ], 'MANIFEST lists exactly every dist file' );
for my $name (@manifest) {
    ok( -f "$dist/$name", "MANIFEST entry exists: $name" );
}

if ( -f "$dist/../Cargo.toml" ) {
    open my $cargo_fh, '<', "$dist/../Cargo.toml" or croak "Cannot read Cargo.toml: $!";
    my $cargo = do { local $/ = undef; <$cargo_fh> };
    close $cargo_fh or croak "Cannot close Cargo.toml: $!";
    my ($version) = $cargo =~ /^version \s* = \s* " ([^"]+) " /xms;
    my $perl_version = $Math::RiceMath::ArchGeom::VERSION;
    $perl_version =~ s/\Av//xms;
    is( $perl_version, $version, 'version matches Cargo.toml' );
}
my $workflow = "$RealBin/../../.github/workflows/cpan.yml";
if ( -f $workflow ) {
    open my $wf_fh, '<', $workflow or croak "Cannot read $workflow: $!";
    my $yaml = do { local $/ = undef; <$wf_fh> };
    close $wf_fh or croak "Cannot close $workflow: $!";
    my ( $before, $publish ) = split /^[ ]{2}publish:\n/xms, $yaml, 2;
    $publish //= q{};
    ok( defined $publish && length $publish, 'workflow has a publish job' );
    like( $yaml,   qr/^\s+-\s+'v\*'\s*$/xms,            'workflow triggers on v* tags' );
    like( $yaml,   qr/^\s+-\s+'perl-v\*'\s*$/xms,       'workflow triggers on perl-v* tags' );
    like( $yaml,   qr/^[ ]{2}workflow_dispatch:/xms,    'workflow has a manual trigger' );
    like( $before, qr/cargo\s+build\s+--locked/xms,     'test job builds the C library' );
    like( $before, qr/-p\s+ricemath-arch-geom-capi/xms, 'test job selects the C library crate' );
    like( $before, qr/tar\s+-xzf/xms,                   'test job unpacks the tarball' );
    like( $before, qr/RICEMATH_ARCH_GEOM_LIB/xms,
        'test job tests the tarball against the C library' );
    like(
        $yaml,
        qr{fastapi\.metacpan\.org/v1/release/Math-RiceMath-ArchGeom-}xms,
        'publish checks MetaCPAN for duplicates'
    );
    like( $publish, qr/^[ ]{4}environment:\s*cpan\s*$/xms,   'publish runs in environment cpan' );
    like( $publish, qr/github\.event_name\s*==\s*'push'/xms, 'publish runs on push events only' );
    like( $publish, qr{startsWith\(github\.ref,\s*'refs/tags/v'\)}xms, 'publish accepts v* tags' );
    like(
        $publish,
        qr{startsWith\(github\.ref,\s*'refs/tags/perl-v'\)}xms,
        'publish accepts perl-v* tags'
    );
    like( $publish, qr/cpan-upload/xms, 'publish uploads with cpan-upload' );
    unlike( $before, qr/cpan-upload/xms, 'the test job never uploads' );
}
is( scalar @Math::RiceMath::ArchGeom::EXPORT_OK, 64, 'both precisions of 32 functions exported' );
done_testing();
