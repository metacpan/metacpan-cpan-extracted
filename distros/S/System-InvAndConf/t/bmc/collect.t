#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use File::Path  qw(make_path);
use File::Slurp qw(read_file write_file);
use File::Temp  qw(tempdir);
use FindBin     qw($Bin);
use Test::More;
use System::InvAndConf::BMC;

no warnings 'redefine';

sub fixture {
	my ($name) = @_;

	return scalar( read_file( $Bin . '/../data/' . $name ) );
}

my $root = tempdir( CLEANUP => 1 );
local $System::InvAndConf::Util::ROOT = $root;

my $structure = System::InvAndConf::DMIDecode::parse( fixture('dmidecode-38.txt') );
my $ipmitool  = '/usr/bin/ipmitool';
local *System::InvAndConf::DMIDecode::run     = sub { return $structure };
local *System::InvAndConf::Sysctl::jailed     = sub { return 0 };
local *System::InvAndConf::Util::find_in_path = sub { return $_[0] eq 'ipmitool' ? $ipmitool : undef };

my %outputs = (
	'mc info'             => fixture('mc-info.txt'),
	'channel info 1'      => fixture('channel-info-lan.txt'),
	'channel info 2'      => fixture('channel-info-ipmb.txt'),
	'channel info 8'      => fixture('channel-info-lan.txt'),
	'lan print 1'         => fixture('lan-print-static.txt'),
	'lan print 8'         => fixture('lan-print-dhcp.txt'),
	'channel getaccess 1' => fixture('getaccess.txt'),
	'channel getaccess 8' => fixture('getaccess-old.txt'),
);
my @calls;
my $timeout;
local *System::InvAndConf::Util::run_command_status = sub {
	my ( $command, @args ) = @_;
	my $call = join( ' ', @args );
	push( @calls, $call );
	$timeout = $System::InvAndConf::Util::TIMEOUT;
	return ( $outputs{$call}, 0 ) if defined( $outputs{$call} );
	return ( '',              1 );
};

my $unread = System::InvAndConf::BMC->collect( os => 'linux' );
is( $unread->{present}, 1, 'no device, present' );
like( $unread->{reason}, qr/no IPMI device/, 'no device, reason' );
is( $unread->{firmware_revision}, undef, 'no device, nothing read' );
is_deeply( [ @{$unread}{qw(lan users)} ], [ [], [] ], 'no device, empty lists' );
is( scalar(@calls), 0, 'no device, ipmitool not run' );

make_path( $root . '/dev' );
write_file( $root . '/dev/ipmi0', '' );

my $bmc = System::InvAndConf::BMC->collect( os => 'linux' );
is( $bmc->{present},           1,            'present' );
is( $bmc->{device},            '/dev/ipmi0', 'device' );
is( $bmc->{interface},         'KCS',        'interface' );
is( $bmc->{reason},            undef,        'no reason' );
is( $bmc->{firmware_revision}, '1.71',       'firmware' );
is( $bmc->{manufacturer_name}, 'Supermicro', 'manufacturer' );
is_deeply( [ map { $_->{channel} } @{ $bmc->{lan} } ], [ 1, 8 ], 'LAN channels' );
is_deeply(
	[ map { $_->{channel} . ':' . $_->{user_id} } @{ $bmc->{users} } ],
	[ '1:2', '1:3', '8:1', '8:2' ],
	'users of each channel'
);
is( $calls[0],                                   'mc info', 'mc info first' );
is( scalar( grep { /\Achannel info / } @calls ), 11,        'channels 1 to 11 looked at' );
is( $timeout,                                    30,        'default timeout' );
is( $System::InvAndConf::Util::TIMEOUT,          120,       'timeout put back' );

@calls = ();
$bmc   = System::InvAndConf::BMC->collect( os => 'linux', channels => [8], timeout => 5 );
is_deeply( \@calls, [ 'mc info', 'channel info 8', 'lan print 8', 'channel getaccess 8' ], 'channels given' );
is( $timeout, 5, 'timeout given' );

delete( $outputs{'lan print 8'} );
ok( !eval { System::InvAndConf::BMC->collect( os => 'linux', channels => [8] ); 1 }, 'dies when lan print fails' );
like( $EVAL_ERROR, qr/\Aipmitool lan print 8 failed/, 'lan print error' );

$ipmitool = undef;
ok( !eval { System::InvAndConf::BMC->collect( os => 'linux' ); 1 }, 'dies without ipmitool' );
like( $EVAL_ERROR, qr/ipmitool is not installed/, 'no ipmitool error' );

is_deeply(
	[ map { [ $_->{device}, $_->{firmware_revision} ] } @{ $bmc->{controllers} } ],
	[ [ $bmc->{device}, $bmc->{firmware_revision} ] ],
	'the BMC as its one row'
);
ok( !grep { exists( $bmc->{controllers}[0]{$_} ) } qw(present lan users controllers), 'without present or the lists' );
is( scalar( @{ $unread->{controllers} } ), 1, 'one that could not be read still a row, saying why' );

$structure = [];
unlink( $root . '/dev/ipmi0' );
my $no_bmc = System::InvAndConf::BMC->collect( os => 'linux' );
is_deeply( delete( $no_bmc->{controllers} ), [], 'no BMC, no row' );
is_deeply(
	$no_bmc,
	{
		present           => 0,
		device            => undef,
		interface         => undef,
		reason            => undef,
		device_id         => undef,
		device_revision   => undef,
		firmware_revision => undef,
		aux_firmware      => undef,
		ipmi_version      => undef,
		manufacturer_id   => undef,
		manufacturer_name => undef,
		product_id        => undef,
		product_name      => undef,
		lan               => [],
		users             => [],
	},
	'no BMC'
);

$structure = undef;
is( System::InvAndConf::BMC->collect( os => 'freebsd' ), undef, 'nothing to go by' );

done_testing;
