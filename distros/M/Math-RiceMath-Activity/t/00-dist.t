package main;

use strict;
use warnings;
use Carp qw(croak);
use File::Find;
use ExtUtils::Manifest qw(maniread);
use version            ();
use Test2::V0;

my $in_perl = -d 'perl';
my $dir     = $in_perl ? 'perl' : q{.};
my $root    = $in_perl ? q{.}   : q{..};

my %on_disk;
find(
    {   no_chdir => 1,
        wanted   => sub {
            return if !-f $_;
            ( my $p = $_ ) =~ s{\A(?:\./)?(?:perl/)?}{}xms;
            return if $p =~ m{\AMETA\.(?:yml|json)\z}xms;
            return if $p =~ m{\AMYMETA\.[^/]+\z}xms;
            return if $p =~ m{\AMakefile(?:\.old)?\z}xms;
            return if $p =~ m{\A(?:pm_to_blib|blib/.*)\z}xms;
            $on_disk{$p} = 1;
            return;
        },
    },
    $dir,
);

my %listed = map { $_ => 1 }
    grep { !m{\A(?:META\.(?:yml|json)|MYMETA\.[^/]+)\z}xms }
    keys %{ maniread("$dir/MANIFEST") };

my @unlisted = grep { !$listed{$_} } sort keys %on_disk;
my @missing  = grep { !$on_disk{$_} } sort keys %listed;
is( \@unlisted, [], 'every file of perl/ is in MANIFEST' );
is( \@missing,  [], 'every MANIFEST line exists' );

my $cargo_version;
if ( -f "$root/Cargo.toml" ) {
    open my $ch, '<', "$root/Cargo.toml" or croak "Cargo.toml: $!";
    while ( my $line = <$ch> ) {
        if ( $line =~ m{\A version \s* = \s* "([^"]+)"}xms ) { $cargo_version = $1; last }
    }
    close $ch or croak "close: $!";
}

ok( lives { require Math::RiceMath::Activity },             'the module loads' );
ok( version::is_strict($Math::RiceMath::Activity::VERSION), 'VERSION is a strict CPAN version' );
if ( defined $cargo_version ) {
    ( my $bare = $Math::RiceMath::Activity::VERSION ) =~ s{\Av}{}xms;
    is( $bare, $cargo_version, 'VERSION equals Cargo.toml' );
}

done_testing;

1;
