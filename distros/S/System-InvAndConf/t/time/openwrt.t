#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use FindBin qw($Bin);
use Test::More;
use File::Slurp qw(read_file);
use System::InvAndConf::Time::Inventory::Sync;
use System::InvAndConf::Time::Inventory::Sync::BusyboxNTPd;
use System::InvAndConf::Time::Inventory::Zone;

require( $Bin . '/lib_fixtures.pl' );

my $S      = 'System::InvAndConf::Time::Inventory::Sync';
my $system = read_file( $Bin . '/../data/openwrt-config-system' );

# busybox ntpd servers from /etc/config/system
{
	local $System::InvAndConf::Util::ROOT = fake_root( { '/etc/config/system' => $system } );
	is_deeply(
		System::InvAndConf::Time::Inventory::Sync::BusyboxNTPd->configured,
		[ map { { name => $_ . '.openwrt.pool.ntp.org', kind => 'server' } } 0 .. 3 ],
		'busybox ntpd servers'
	);
}
{
	local $System::InvAndConf::Util::ROOT = fake_root( {} );
	is_deeply( System::InvAndConf::Time::Inventory::Sync::BusyboxNTPd->configured, [], 'no config, no servers' );
}

# sysntpd running, nothing to ask it
{
	local $System::InvAndConf::Util::ROOT = fake_root( { '/etc/config/system' => $system } );
	my @asked;
	no warnings 'redefine';
	local *System::InvAndConf::Services::status = sub {
		my ( $class, %opts ) = @_;
		@asked = @{ $opts{services} };
		my %status;
		foreach my $name (@asked) {
			$status{$name} = { exists => 0, enabled => 0, running => 0 };
		}
		$status{sysntpd} = { exists => 1, enabled => 1, running => 1 };
		return \%status;
	};
	my $sync = $S->collect( os => 'linux' );
	ok( ( grep { $_ eq 'sysntpd' } @asked ), 'sysntpd asked about' );
	is( $sync->{daemon},     'busybox_ntpd', 'busybox ntpd' );
	is( $sync->{running},    1,              'running' );
	is( $sync->{synced},     undef,          'sync not known' );
	is( $sync->{raw}{error}, undef,          'no error for a daemon that can not be asked' );
	is_deeply(
		$sync->{servers}[0],
		{
			name       => '0.openwrt.pool.ntp.org',
			kind       => 'server',
			configured => 1,
			in_use     => undef,
			selected   => 0,
			raw        => { addresses => [] },
		},
		'server, in use not known'
	);
}

# timezone from zonename, as /etc/localtime links into /tmp
{
	my $root = fake_root( { '/etc/config/system' => $system } );
	symlink( '/tmp/localtime', $root . '/etc/localtime' );
	local $System::InvAndConf::Util::ROOT = $root;
	is( System::InvAndConf::Time::Inventory::Zone->collect( os => 'linux' )->{timezone}, 'UTC', 'zonename' );
}
{
	local $System::InvAndConf::Util::ROOT
		= fake_root( { '/etc/config/system' => "config system\n\toption zonename 'America/New York'\n" } );
	is( System::InvAndConf::Time::Inventory::Zone::uci_zone(), 'America/New_York', 'LuCI zone name' );
}
{
	local $System::InvAndConf::Util::ROOT = fake_root( { '/etc/config/system' => "config system\n" } );
	is( System::InvAndConf::Time::Inventory::Zone::uci_zone(), undef, 'no zonename' );
}

done_testing;
