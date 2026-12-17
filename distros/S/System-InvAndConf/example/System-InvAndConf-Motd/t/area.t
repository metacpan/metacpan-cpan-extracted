#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use System::InvAndConf;
use System::InvAndConf::Util;
use System::InvAndConf::Test qw(area_ok part_ok unit_ok section_ok);
use System::InvAndConf::Motd;

area_ok('System::InvAndConf::Motd');
part_ok('System::InvAndConf::Motd::Inventory::Message');
unit_ok('System::InvAndConf::Motd::Config');

# Util::ROOT is put in front of every path read, so the part reads
# $root/etc/motd rather than the real one.
my $root = tempdir( CLEANUP => 1 );
local $System::InvAndConf::Util::ROOT = $root;

# os is given each time, so these pass on FreeBSD too, where the path
# would be /etc/motd.template. solaris stands in for an OS with no motd.

my $M = 'System::InvAndConf::Motd::Inventory::Message';
is( $M->collect( os => 'linux' ),   undef, 'no motd' );
is( $M->collect( os => 'solaris' ), undef, 'an OS with no motd known' );

make_path( $root . '/etc' );
open( my $fh, '>', $root . '/etc/motd' ) or die($OS_ERROR);
print $fh "Authorized use only.\nCall x1234.\n";
close($fh);

my $message = $M->collect( os => 'linux' );
is( $message->{path},  '/etc/motd', 'its path' );
is( $message->{lines}, 2,           'its lines' );
like( $message->{sha256}, qr/\A[0-9a-f]{64}\z/, 'its hash' );

is_deeply( System::InvAndConf::Motd->collect( os => 'linux' ), { message => $message }, 'the area' );

# registered, its unit is placed among the built-in ones, needing users
System::InvAndConf->register_area('System::InvAndConf::Motd');
my ($unit) = grep { $_->{key} eq 'motd' } @{ System::InvAndConf->config_units };
is( $unit->{registered}, 1,       'its unit is registered' );
is( $unit->{needs}[0],   'users', 'needing users' );
my @keys = map { $_->{key} } @{ System::InvAndConf->config_units };
ok( ( grep { $keys[$_] eq 'users' } 0 .. $#keys )[0] < ( grep { $keys[$_] eq 'motd' } 0 .. $#keys )[0], 'so after it' );

# and what its part gave is what its section says
section_ok( 'motd_message', $message );

done_testing;
