package main;

use strict;
use warnings;
use Test2::V0;
use File::Find          ();
use File::Spec          ();
use FindBin             ();
use Carp                qw(croak);
use version             ();
use ExtUtils::MakeMaker ();

my $perl_dir = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );
my $root     = File::Spec->catdir( $perl_dir,     File::Spec->updir );

my $build_file = qr/\A (?: Makefile (?: [.]old )? | pm_to_blib ) \z/xms;
my $meta_file  = qr/\A (?: MYMETA[.] | META[.](?:yml|json) \z )/xms;
my %on_disk;
File::Find::find(
    {   no_chdir => 1,
        wanted   => sub {
            return if -d $File::Find::name;
            my $rel = File::Spec->abs2rel( $File::Find::name, $perl_dir );
            $rel =~ s{\\}{/}gxms;
            return if $rel =~ m{\A blib/}xms || $rel =~ $build_file || $rel =~ $meta_file;
            $on_disk{$rel} = 1;
        },
    },
    $perl_dir,
);

my %in_manifest;
open my $fh, '<', File::Spec->catfile( $perl_dir, 'MANIFEST' ) or croak "MANIFEST: $!";
while ( my $line = <$fh> ) {
    chomp $line;
    next if $line eq q{};
    $line =~ s{\s.*}{}xms;
    next if $line =~ m{\A META[.](?:yml|json) \z}xms;
    $in_manifest{$line} = 1;
}
close $fh or croak "MANIFEST: $!";

is( [ grep { !$in_manifest{$_} } sort keys %on_disk ], [], 'every file of perl/ is in MANIFEST' );
is( [ grep { !$on_disk{$_} } sort keys %in_manifest ], [], 'every MANIFEST line exists' );

my $cargo_file = File::Spec->catfile( $root, 'Cargo.toml' );
my $cargo_version;
if ( -f $cargo_file ) {
    open my $cargo, '<', $cargo_file or croak "Cargo.toml: $!";
    while ( my $line = <$cargo> ) {
        if ( $line =~ m{\A version \s* = \s* "([^"]+)"}xms ) {
            $cargo_version = $1;
            last;
        }
    }
    close $cargo or croak "Cargo.toml: $!";
}

my $version = MM->parse_version(
    File::Spec->catfile( $perl_dir, 'lib', 'Math', 'RiceMath', 'Orthopoly.pm' ) );
ok( version::is_strict($version), '$VERSION is strict' );
is( $version, 'v0.1.2', 'distribution version is v0.1.2' );
if ( defined $cargo_version ) {
    ( my $plain = $version ) =~ s{\A v}{}xms;
    is( $plain, $cargo_version, '$VERSION equals the Cargo.toml version' );
}

done_testing;

1;
