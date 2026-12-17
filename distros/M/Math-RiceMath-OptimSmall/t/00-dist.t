#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;

use Test2::V0;
use English    qw( -no_match_vars );
use File::Find qw(find);
use FindBin    qw($Bin);
use Cwd        qw(abs_path);
use Carp       qw(croak);

my $dist = abs_path("$Bin/..");

# Given the dist, when loaded, then its public package is available.
ok lives { require Math::RiceMath::OptimSmall; }, "public module loads";

# Given MANIFEST, when compared with the dist, then neither side has missing files.
open my $manifest, q{<}, "$dist/MANIFEST" or croak "Cannot open MANIFEST: $OS_ERROR";
my @listed = <$manifest>;
close $manifest or croak "Cannot close MANIFEST: $OS_ERROR";
chomp @listed;

# MakeMaker appends descriptions after file names in a generated MANIFEST.
s/\s+.*\z//xms for @listed;
my $meta      = qr{(?: MY )? META [.] (?: yml | json )}xms;
my $build     = qr{Makefile (?: [.]old )? | pm_to_blib | blib/.*}xms;
my $generated = qr{\A (?: $meta | $build ) \z}xms;
@listed = sort grep { $_ !~ $generated } @listed;
my @actual;
find(
    {   wanted => sub {
            if ( -f $File::Find::name ) {
                my $name = $File::Find::name;
                $name =~ s{\A\Q$dist\E/}{}xms;
                push @actual, $name if $name !~ $generated;
            }
            return;
        },
        no_chdir => 1,
    },
    $dist
);
is \@listed, [ sort @actual ], "MANIFEST lists every distribution file exactly once";
for my $name (@listed) {
    ok -f "$dist/$name", "MANIFEST entry exists: $name";
}

# Given Cargo.toml, when it exists, then the Perl version matches (a CPAN tarball has no Cargo.toml).
if ( -f "$dist/../Cargo.toml" ) {
    open my $cargo, q{<}, "$dist/../Cargo.toml" or croak "Cannot open Cargo.toml: $OS_ERROR";
    my $version;
    while ( my $line = <$cargo> ) {
        if ( $line =~ /\A version \s* = \s* " ([^"]+) " /xms ) {
            $version = $1;
            last;
        }
    }
    close $cargo or croak "Cannot close Cargo.toml: $OS_ERROR";
    ok defined $version, "Cargo package version found";
    ( my $perl_version = $Math::RiceMath::OptimSmall::VERSION ) =~ s/\A v//xms;
    is $perl_version, $version, "Perl and Cargo versions agree";
}

# Given the version, when checked, then it is a strict version string.
require version;
ok version::is_strict($Math::RiceMath::OptimSmall::VERSION), 'VERSION is strict';

done_testing;
