package main;

use 5.020;
use strict;
use warnings;
use autodie    qw(open close);
use Cwd        qw(abs_path);
use File::Find qw(find);
use FindBin    qw($Bin);
use Test2::V0;

use Math::RiceMath::Sections ();

my $dist = abs_path("$Bin/..");
my @files;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $File::Find::name;
            my $relative = substr $File::Find::name, length($dist) + 1;
            return if $relative =~ /\AMETA\.(?:yml|json)\z/xms;
            return if $relative =~ /\AMYMETA\.[^\/]+\z/xms;
            return if $relative =~ /\AMakefile(?:\.old)?\z/xms;
            return if $relative eq 'pm_to_blib';
            return if $relative =~ m{\Ablib/}xms;
            push @files, substr $File::Find::name, length($dist) + 1;
        },
    },
    $dist
);

open my $manifest, '<', "$dist/MANIFEST";
my @listed = <$manifest>;
close $manifest;
chomp @listed;
s/\s+.*\z//xms for @listed;
@listed = grep { !/\A(?:META\.(?:yml|json)|MYMETA\.[^\/]+)\z/xms } @listed;
is( [ sort @listed ], [ sort @files ], 'MANIFEST lists every distribution file exactly once' );
for my $file (@listed) {
    ok( -f "$dist/$file", "MANIFEST entry exists: $file" );
}

if ( -f "$dist/../Cargo.toml" ) {
    open my $cargo, '<', "$dist/../Cargo.toml";
    my $version;
    while ( my $line = <$cargo> ) {
        if ( $line =~ /\A version \s* = \s* " ([^"]+) " /xms ) {
            $version = $1;
            last;
        }
    }
    close $cargo;
    ok( defined $version, 'Cargo.toml declares a version' );
    my $perl_version = Math::RiceMath::Sections->VERSION;
    $perl_version =~ s/\Av//xms;
    is( $perl_version, $version, 'Perl and Cargo versions agree' );
}
ok( Math::RiceMath::Sections->can('VERSION'), 'module loads' );

done_testing;

1;
