package main;

use 5.020;
use strict;
use warnings;

use Carp qw(croak);
use Test2::V0;
use File::Find                qw(find);
use FindBin                   qw($Bin);
use Math::RiceMath::Acoustics ();
use version                   ();

my $dist     = "$Bin/..";
my $metadata = qr/(?:META[.](?:yml|json)|MYMETA[.].*)/xms;
open my $manifest_file, '<', "$dist/MANIFEST" or croak "Cannot open MANIFEST: $!";
my @manifest;
while ( my $line = <$manifest_file> ) {
    chomp $line;
    $line =~ s/\s+.*\z//xms;
    push @manifest, $line if length $line && $line !~ /\A$metadata\z/xms;
}
close $manifest_file or croak "Cannot close MANIFEST: $!";

my $generated = qr/(?:$metadata|Makefile|pm_to_blib|MANIFEST[.]bak)/xms;
my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            return if $File::Find::name =~ m{/$generated\z}xms;
            return if $File::Find::name =~ m{/blib/}xms;
            my $relative = substr $File::Find::name, length($dist) + 1;
            push @files, $relative;
        },
    },
    $dist
);
is( [ sort @manifest ], [ sort @files ], 'MANIFEST lists every distribution file exactly once' );
for my $file (@manifest) {
    ok( -f "$dist/$file", "MANIFEST entry exists: $file" );
}

my $cargo = "$dist/../Cargo.toml";
if ( -f $cargo ) {
    open my $cargo_file, '<', $cargo or croak "Cannot open Cargo.toml: $!";
    my $version;
    while ( my $line = <$cargo_file> ) {
        if ( $line =~ /\A version \s* = \s* " ([^"]+) " /xms ) {
            $version = $1;
            last;
        }
    }
    close $cargo_file or croak "Cannot close Cargo.toml: $!";
    ok( defined $version, 'Cargo.toml declares a version' );
    ( my $perl_version = $Math::RiceMath::Acoustics::VERSION ) =~ s/\Av//xms;
    is( $perl_version, $version, 'Perl and Rust versions agree' );
}
ok( version::is_strict($Math::RiceMath::Acoustics::VERSION), 'VERSION is a strict CPAN version' );
ok( Math::RiceMath::Acoustics->can('import'),                'module loads with an exporter' );

done_testing;

1;
