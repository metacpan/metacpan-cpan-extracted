#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use FindBin qw($Bin);
use Test::More;
use System::InvAndConf::Test qw(fake_commands);
use System::InvAndConf::Shares;
use System::InvAndConf::Shares::SMB;

require( $Bin . '/lib_fixtures.pl' );

no warnings qw(redefine once);

my $S = 'System::InvAndConf::Shares::SMB';

is( $S->can('normalize_name')->('  Read   Only '), 'read only', 'name normalized' );
is_deeply(
	[ $S->can('list_values')->('@staff, "Some User" bob EXCEPT 10.0.0.9') ],
	[ '@staff', 'Some User', 'bob', '10.0.0.9' ],
	'list values'
);
is( $S->can('true')->('Yes'), 1, 'true' );
is( $S->can('true')->('no'),  0, 'false' );

my %installed;
my %commands;
local *System::InvAndConf::Util::find_in_path       = sub { return $installed{ $_[0] } ? '/usr/bin/' . $_[0] : undef };
local *System::InvAndConf::Util::run_command_status = fake_commands( \%commands );
%installed = ( smbd => 1, testparm => 1, net => 1, zfs => 1 );
%commands  = (
	'testparm -s'                                                         => fixture('testparm-s.txt'),
	'net usershare info'                                                  => fixture('net-usershare-info.txt'),
	'zfs get -H -o name,property,value -t filesystem sharesmb,mountpoint' => fixture('zfs-get-sharesmb.txt'),
);
my $smb = $S->collect( os => 'linux' );
is_deeply(
	[ map { $_->{name} . ' ' . $_->{source} } @{ $smb->{shares} } ],
	[
		'homes testparm',
		'data testparm',
		'pub testparm',
		'music usershare',
		'tank_media usershare',
		'docs zfs:tank/docs'
	],
	'shares, ZFS where no usershare covers it'
);
my ($data) = grep { $_->{name} eq 'data' } @{ $smb->{shares} };
is_deeply( [ @{$data}{qw(path read_only guest_ok comment)} ], [ '/srv/data', 0, 0, 'Team data' ], 'share fields' );
is( ( grep { $_->{name} eq 'pub' } @{ $smb->{shares} } )[0]{guest_ok}, 1, 'guest ok' );
is_deeply(
	[
		map  { join( ' ', $_->{client}, $_->{kind}, @{ $_->{options} } ) }
		grep { $_->{name} eq 'data' } @{ $smb->{clients} }
	],
	[
		'10.0.0.0/24 host allow',
		'10.0.0.9 host allow',
		'@staff group valid write',
		'Some User user valid',
		'bob user valid'
	],
	'clients from the options'
);
is_deeply(
	[
		map  { join( ' ', $_->{client}, $_->{kind}, @{ $_->{options} } ) }
		grep { $_->{name} eq 'music' } @{ $smb->{clients} }
	],
	[ '* any R', 'someone user F' ],
	'usershare ACL'
);
is_deeply(
	$smb->{settings},
	[
		{ name => 'log file',     value => '/var/log/samba/log.%m' },
		{ name => 'map to guest', value => 'Bad User' },
		{ name => 'server role',  value => 'standalone server' },
		{ name => 'workgroup',    value => 'HOME' },
	],
	'global settings'
);

# testparm and a stock smb.conf, but no smbd, so not a Samba server
%installed = ( testparm => 1, net => 1, zfs => 1 );
is_deeply(
	$S->collect( os => 'linux' ),
	{ shares => [], clients => [], settings => [], errors => [] },
	'nothing without smbd'
);

# both, via System::InvAndConf::Shares
{
	local $System::InvAndConf::Util::ROOT = fake_root( { '/etc/exports' => "/srv/data 10.0.0.0/24(rw)\n" } );
	%installed = ( smbd => 1, testparm => 1, exportfs => 1 );
	%commands  = ( 'testparm -s' => fixture('testparm-s.txt'), 'exportfs -v' => '' );
	my $shares = System::InvAndConf::Shares->collect( os => 'linux' );
	is_deeply( [ sort( keys( %{$shares} ) ) ], [qw(all nfs smb)], 'both protocols, a part each, and both together' );
	is_deeply(
		[ map { $_->{protocol} . ' ' . $_->{name} } @{ $shares->{all}{shares} } ],
		[ 'nfs /srv/data', 'smb homes', 'smb data', 'smb pub' ],
		'all, the shares of both, by protocol'
	);
	is_deeply(
		[ sort( keys( %{ $shares->{all}{shares}[0] } ) ) ],
		[qw(comment filesystem guest_ok name path protocol raw read_only source)],
		'each as a row'
	);
	is_deeply(
		[ @{ $shares->{all}{clients}[0] }{qw(protocol name client)} ],
		[ 'nfs', '/srv/data', '10.0.0.0/24' ],
		'the clients'
	);
	is_deeply( [ @{ $shares->{all}{settings}[-1] }{qw(protocol name)} ], [ 'smb', 'workgroup' ], 'and the settings' );
	is_deeply( [ map { $_->{name} } @{ $shares->{nfs}{shares} } ],       ['/srv/data'],          'NFS shares' );
	is_deeply( [ map { $_->{name} } @{ $shares->{smb}{shares} } ],       [qw(homes data pub)],   'SMB shares' );
	is_deeply(
		$shares->{nfs}{clients}[0],
		{
			name          => '/srv/data',
			client        => '10.0.0.0/24',
			kind          => 'network',
			options       => ['rw'],
			exported_with => [],
			source        => '/etc/exports:1'
		},
		'NFS client'
	);
	is( $shares->{smb}{settings}[-1]{name}, 'workgroup', 'SMB settings' );
	is_deeply( [ $shares->{nfs}{errors}, $shares->{smb}{errors} ], [ [], [] ], 'no errors' );

	# one failing outright is skipped by path, the other still there
	no warnings 'redefine';
	local *System::InvAndConf::Shares::SMB::collect = sub { die("testparm failed\n") };
	my %report = ( skipped => [], errors => {} );
	$shares = System::InvAndConf::Shares->collect( os => 'linux', collected => \%report );
	is_deeply( [ keys( %{$shares} ) ], ['nfs'], 'SMB left out, and both together with it' );
	is_deeply(
		$report{errors},
		{ 'shares.smb' => 'testparm failed', 'shares.all' => 'smb: testparm failed' },
		'and skipped with why'
	);

	# what a part says is wrong, without failing
	local *System::InvAndConf::Shares::SMB::collect
		= sub { return { shares => [], clients => [], settings => [], errors => ['testparm -s exited 1'] } };
	%report = ( skipped => [], errors => {} );
	System::InvAndConf::Shares->collect( os => 'linux', collected => \%report );
	is_deeply( $report{warnings}, { 'shares.all' => 'smb: testparm -s exited 1' }, 'a warning, still collected' );
	is_deeply( $report{skipped},  [],                                              'so not skipped' );
}

done_testing;
