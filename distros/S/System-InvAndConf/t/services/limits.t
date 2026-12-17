#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use System::InvAndConf;
use System::InvAndConf::Util;
use System::InvAndConf::Services::Limits;

my $L = 'System::InvAndConf::Services::Limits';

# systemd
my $show = <<'SHOW';
Id=nginx.service
MemoryMax=2147483648
CPUQuotaPerSecUSec=500ms
TasksMax=4915

Id=redis.service
MemoryMax=infinity
CPUQuotaPerSecUSec=infinity
TasksMax=512

Id=plain.service
MemoryMax=infinity
CPUQuotaPerSecUSec=infinity
TasksMax=4915
SHOW
is_deeply(
	$L->can('parse_systemctl_show')->( $show, '4915' ),
	[
		{
			subject_kind => 'service',
			subject      => 'nginx',
			resource     => 'memory',
			action       => 'limit',
			amount       => 2147483648,
			per          => undef,
			source       => 'systemd'
		},
		{
			subject_kind => 'service',
			subject      => 'nginx',
			resource     => 'cpu',
			action       => 'limit',
			amount       => 50,
			per          => undef,
			source       => 'systemd'
		},
		{
			subject_kind => 'service',
			subject      => 'redis',
			resource     => 'tasks',
			action       => 'limit',
			amount       => 512,
			per          => undef,
			source       => 'systemd'
		},
	],
	'systemd limits, infinity and the default TasksMax left out'
);
is( scalar( @{ $L->can('parse_systemctl_show')->( $show, undef ) } ),
	5, 'without a default, every TasksMax is a limit' );

# collect under systemd, with the services asked about at once
{
	no warnings qw(redefine once);
	my @ran;
	my $root = tempdir( CLEANUP => 1 );
	make_path("$root/run/systemd/system");
	local $System::InvAndConf::Util::ROOT         = $root;
	local *System::InvAndConf::Util::find_in_path = sub { return '/bin/systemctl' };
	local *System::InvAndConf::Util::run_command  = sub {
		push( @ran, [@_] );
		return "DefaultTasksMax=4915\n" if $_[-1] eq 'DefaultTasksMax';
		return $show;
	};
	is( scalar( @{ $L->collect( os => 'linux', services => [ 'nginx', 'redis', undef, 'plain' ] ) } ),
		3, 'limits collected' );
	is_deeply( [ @{ $ran[1] }[ -3 .. -1 ] ], [ 'nginx', 'redis', 'plain' ], 'every service asked about at once' );
	@ran = ();
	is_deeply( $L->collect( os => 'linux' ), [], 'no services, no limits' );
	is_deeply( \@ran,                        [], 'and nothing asked' );

	# as a late part, for the services of the report
	@ran = ();
	my $limits = $L->inventory(
		os        => 'linux',
		collected => { services => { rows => [ { name => 'nginx' }, { name => 'redis' } ] }, errors => {} }
	);
	is( scalar( @{$limits} ), 3, 'inventory, the limits of the services of the report' );
	is_deeply( [ @{ $ran[1] }[ -2, -1 ] ], [ 'nginx', 'redis' ], 'asked about by name' );
	is( $L->inventory( os => 'linux', collected => { errors => {} } ), undef, 'none without its services' );

	local $System::InvAndConf::Util::ROOT = tempdir( CLEANUP => 1 );
	is_deeply( $L->collect( os => 'linux', services => ['nginx'] ), [], 'not under systemd, none' );
}

# FreeBSD
{
	no warnings qw(redefine once);
	local *System::InvAndConf::Util::find_in_path = sub { return '/usr/bin/rctl' };
	local *System::InvAndConf::Util::run_command  = sub { return undef };
	ok( !eval { $L->collect( os => 'freebsd' ); 1 }, 'rctl failing dies' );
	like( $EVAL_ERROR, qr/racct/, 'saying why' );
	local *System::InvAndConf::Util::run_command = sub { return "jail:www:memoryuse:deny=2147483648\n" };
	is_deeply(
		[ @{ $L->collect( os => 'freebsd' )->[0] }{qw(subject_kind subject resource action amount source)} ],
		[ 'jail', 'www', 'memoryuse', 'deny', 2147483648, 'rctl' ],
		'rctl rules, with or without services'
	);
	local *System::InvAndConf::Util::find_in_path = sub { return undef };
	is_deeply( $L->collect( os => 'freebsd' ), [], 'no rctl, none' );
}

is( System::InvAndConf->sections->{resource_limits}{path}, 'services.resource_limits', 'the section, at its path' );
is( scalar( grep { !defined( $_->{path} ) } values( %{ System::InvAndConf->sections } ) ),
	0, 'every section has a path' );

done_testing;
