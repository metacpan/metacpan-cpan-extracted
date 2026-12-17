package main;

use 5.020;
use strict;
use warnings;
use autodie qw(open close);

use File::Find qw(find);
use FindBin    qw($Bin);

BEGIN {
    if ( !eval { require Test2::V0; Test2::V0->import; 1; } ) {
        print "1..0 # SKIP Test2::V0 is not installed\n";
        exit 0;
    }
}

# Given the dist, when its inventory is read, then MANIFEST covers every file.
my $dist = "$Bin/..";
open my $manifest, '<', "$dist/MANIFEST";
my @listed = <$manifest>;
chomp @listed;

# MakeMaker adds metadata entries with descriptions to the packed MANIFEST.
s/\s.*\z//msx for @listed;
@listed = sort grep { !/\AMETA[.](?:yml|json)\z/msx } @listed;
close $manifest;
my @found;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $path = $File::Find::name;
            $path =~ s{\A\Q$dist\E/}{}msx;
            return if $path =~ m{\A(?:META[.](?:yml|json)|MYMETA[.].*|Makefile|pm_to_blib)\z}msx;
            return if $path =~ m{\Ablib/}msx;
            push @found, $path;
        },
    },
    $dist,
);
is( \@listed, [ sort @found ], 'MANIFEST lists every distribution file exactly once' );
for my $path (@listed) {
    ok( -f "$dist/$path", "MANIFEST entry exists: $path" );
}

# Given the crate version, when the module loads, then its version agrees.
require Math::RiceMath::Sampling::Library;
SKIP: {
    my $found = eval { Math::RiceMath::Sampling::Library::find() };
    skip 'no native library installed: module load skipped', ( -f "$dist/../Cargo.toml" ? 3 : 1 )
        if !$found;
    ok( lives { require Math::RiceMath::Sampling; }, 'module loads' );
    if ( -f "$dist/../Cargo.toml" ) {
        open my $cargo, '<', "$dist/../Cargo.toml";
        my $text = do { local $/ = undef; <$cargo> };
        my ($version) = $text =~ /^version\s*=\s*"([^"]+)"/msx;
        close $cargo;
        ok( defined $version, 'Cargo.toml declares a version' );
        ( my $perl_version = $Math::RiceMath::Sampling::VERSION ) =~ s/\Av//msx;
        is( $perl_version, $version, 'Perl and Cargo versions agree' );
    }
}

done_testing;

1;
