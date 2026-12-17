#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path rmtree);
use System::InvAndConf::Util;
use System::InvAndConf::Power;
use System::InvAndConf::Power::Inventory::UPS;

my $U = 'System::InvAndConf::Power::Inventory::UPS';

my $root  = tempdir( CLEANUP => 1 );
my $write = sub {
	my ( $path, $content ) = @_;
	( my $dir = $root . $path ) =~ s{/[^/]+\z}{};
	make_path($dir);
	open( my $fh, '>', $root . $path ) or die($OS_ERROR);
	print $fh $content;
	close($fh);
};
local $System::InvAndConf::Util::ROOT = $root;

is_deeply( $U->collect,                        [],            'neither set up' );
is_deeply( System::InvAndConf::Power->collect, { ups => [] }, 'the area' );

# NUT off, as shipped
$write->( '/etc/nut/nut.conf', "MODE=none\n" );
is_deeply( $U->collect, [], 'NUT with MODE none' );

# NUT driving one UPS, watching it and one on another host
$write->( '/etc/nut/nut.conf', qq{# comment\nMODE="netserver"\n} );
$write->(
	'/etc/nut/ups.conf',
	qq{maxretry = 3\n[rack1]\n\tdriver = usbhid-ups\n\tport = auto\n\tdesc = "Rack 1"\n[spare]\n\tdriver = dummy-ups\n\tport = spare.dev\n}
);
$write->(
	'/etc/nut/upsmon.conf',
	"MONITOR rack1\@localhost 1 monuser secret primary\nMONITOR rack2\@ups2.example.org:3493 0 monuser secret slave\n"
);
$write->( '/run/nut/upsmon.pid', $PID . "\n" );
my %nut = (
	software => 'nut',
	mode     => 'netserver',
	running  => 1,
);
is_deeply(
	$U->collect,
	[
		{
			%nut,
			name        => 'rack1',
			server      => undef,
			driver      => 'usbhid-ups',
			port        => 'auto',
			description => 'Rack 1',
			role        => 'primary',
			shutdown    => 1
		},
		{
			%nut,
			name        => 'rack2',
			server      => 'ups2.example.org',
			driver      => undef,
			port        => undef,
			description => undef,
			role        => 'secondary',
			shutdown    => 0
		},
		{
			%nut,
			name        => 'spare',
			server      => undef,
			driver      => 'dummy-ups',
			port        => 'spare.dev',
			description => undef,
			role        => undef,
			shutdown    => 0
		},
	],
	'watched, remote, and only driven'
);
$write->( '/run/nut/upsmon.pid', "not a pid\n" );
is( $U->collect->[0]{running}, 0, 'not running' );
rmtree( $root . '/etc/nut' );

# apcupsd, off on Debian until configured
$write->( '/etc/apcupsd/apcupsd.conf', "## comment\nUPSNAME office\nUPSTYPE usb\nDEVICE\nNETSERVER on\n" );
$write->( '/etc/default/apcupsd',      "ISCONFIGURED=no\n" );
is_deeply( $U->collect, [], 'apcupsd not configured' );
$write->( '/etc/default/apcupsd', "ISCONFIGURED=yes\n" );
is_deeply(
	$U->collect,
	[
		{
			software    => 'apcupsd',
			name        => 'office',
			mode        => 'netserver',
			server      => undef,
			driver      => 'usb',
			port        => undef,
			description => undef,
			role        => undef,
			shutdown    => 1,
			running     => 0
		}
	],
	'apcupsd serving a USB UPS'
);

$write->(
	'/etc/apcupsd/apcupsd.conf',
	"UPSCABLE ether\nUPSTYPE net\nDEVICE ups1.example.org:3551\nBATTERYLEVEL -1\nMINUTES -1\nTIMEOUT 0\n"
);
my $client = $U->collect->[0];
is_deeply(
	[ @{$client}{qw(name mode server port shutdown)} ],
	[ 'apcupsd', 'netclient', 'ups1.example.org', undef, 0 ],
	'apcupsd as a client that never shuts down'
);

# on the host, its conf, which comes with the package, is not enough
{
	no warnings qw(redefine);
	my $enabled   = [];
	my $read_root = \&System::InvAndConf::Util::read_root;
	local $System::InvAndConf::Util::ROOT      = '';
	local *System::InvAndConf::Util::read_root = sub {
		local $System::InvAndConf::Util::ROOT = $root;
		return $read_root->(@_);
	};
	local *System::InvAndConf::Services::enabled = sub { return $enabled };
	is_deeply( $U->collect, [], 'apcupsd neither running nor started at boot' );
	$enabled = ['apcupsd.service'];
	is( scalar( @{ $U->collect } ), 1, 'apcupsd started at boot' );
	$enabled = [];
	$write->( '/run/apcupsd.pid', $PID . "\n" );
	is( $U->collect->[0]{running}, 1, 'apcupsd running' );
	unlink( $root . '/run/apcupsd.pid' );
	$enabled = undef;
	is( scalar( @{ $U->collect } ), 1, 'apcupsd when services can not be listed' );
}

done_testing;
