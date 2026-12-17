#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Temp   qw(tempdir);
use File::Slurp  qw(read_file write_file);
use File::Path   qw(make_path);
use MIME::Base64 qw(encode_base64);
use System::Tasks::UnitConfig;
use System::InvAndConf::Network::Config::DHCPServer;
use System::Tasks;

my $U = 'System::Tasks::UnitConfig';
my $C = {
	plan   => sub { return $U->can('plan')->( unit => 'dhcp_server', @_ ) },
	report => $U->can('report'),
};

my $error_of = sub {
	my ($code) = @_;
	return eval { $code->(); 1 } ? '' : $EVAL_ERROR;
};

# reading
is( $C->{plan}->( details => {} )->{missing}, 1, 'no config' );
# what the library's own check says, so its wording can change
my $bad_dhcp = { daemon => 'kea', scopes => { '192.0.2.1/24' => {} } };
is( $error_of->( sub { $C->{plan}->( details => { config => $bad_dhcp } ) } ),
	'config is not valid, '
		. join( ', ', System::InvAndConf::Network::Config::DHCPServer->check_config($bad_dhcp) ) . "\n",
	'checked' );

# planning, with facts given
my $facts = {
	os      => 'linux',
	root    => 1,
	init    => 'systemd',
	daemon  => 'dnsmasq',
	dnsmasq => {
		main_path  => '/etc/dnsmasq.conf',
		main       => "dhcp-host=52:54:00:00:00:77,10.1.0.7\n",
		ours_path  => '/etc/dnsmasq-dangernoodle.conf',
		ours       => undef,
		hosts_path => '/etc/dnsmasq-dangernoodle.hosts',
		hosts      => undef,
		installed  => 1,
		pid        => 4242,
		others     => { ranges => [], hosts => ['52:54:00:00:00:77,10.1.0.7'] },
	},
};
my $config = {
	daemon       => 'dnsmasq',
	scopes       => { '192.0.2.0/24' => { ranges => ['192.0.2.100-192.0.2.200'] } },
	reservations => { printer        => { mac    => '52:54:00:12:34:56', ip => '192.0.2.5' } },
};
my $plan = $C->{plan}->( details => { config => $config }, facts => $facts );
is( $plan->{error}, undef, 'planned' );
# each step by its name and what it is for, not its summary, which is the
# library's wording
is_deeply(
	[ map { $_->{name} . ' ' . ( $_->{item} // $_->{path} ) } @{ $plan->{plan}{steps} } ],
	[
		'write /etc/dnsmasq-dangernoodle.conf',
		'write /etc/dnsmasq-dangernoodle.hosts',
		'edit /etc/dnsmasq.conf',
		'check dnsmasq',
		'restart dnsmasq',
	],
	'steps'
);
is( System::Tasks::plan_failed($plan), 0, 'nothing refused' );
$plan = $C->{plan}->(
	details => {
		config => { %{$config}, reservations => { clash => { mac => '52:54:00:00:00:77', ip => '192.0.2.7' } } }
	},
	facts => $facts
);
is( System::Tasks::plan_failed($plan), 1, 'a clash fails it' );
like(
	$C->{report}->( $plan, [] ),
	qr/^dnsmasq clash: has the same mac as a dhcp-host elsewhere in dnsmasq's config$/m,
	'refusal reported'
);
$plan = $C->{plan}->( details => { config => $config, dry_run => 1 }, facts => { %{$facts}, root => 0 } );
like(
	$C->{report}->($plan),
	qr/\Adry run, nothing was changed\nwould write \/etc\/dnsmasq-dangernoodle.conf\n/,
	'dry run report, without root'
);
$plan = $C->{plan}->( details => { config => $config }, facts => { %{$facts}, root => 0 } );
# why is the library's to say, so only that it says one, and it is reported
ok( defined( $plan->{error} ) && $plan->{error} ne '', 'needs root' );
is( $C->{report}->($plan), "not done, $plan->{error}\n", 'reported' );
is( $C->{report}->( { unit => 'dhcp_server', missing => 1 } ),
	"no dhcp server config given, nothing to do\n", 'missing' );

# running, the files written for real, the check and restart stand ins
{
	my $tmp = tempdir( CLEANUP => 1 );
	make_path("$tmp/root/etc");
	write_file( "$tmp/root/etc/dnsmasq.conf", "port=0\n" );
	local $System::InvAndConf::Util::ROOT = "$tmp/root";
	no warnings qw(redefine once);
	my $planned;
	local *System::Tasks::UnitConfig::plan = sub { return $planned };
	my $run = sub {
		return System::Tasks->new( tmp_dir => "$tmp/tmp" )->run(
			task       => { id => 9, job_type => 'dhcp_server_config', job_details => {}, run_timeout => 60 },
			output_dir => "$tmp/out",
		);
	};
	my $write = {
		name    => 'write',
		kind    => 'dnsmasq',
		group   => 'dnsmasq',
		item    => '/etc/dnsmasq-dangernoodle.hosts',
		path    => '/etc/dnsmasq-dangernoodle.hosts',
		content => "52:54:00:12:34:56,192.0.2.5,printer\n",
		summary => 'write /etc/dnsmasq-dangernoodle.hosts',
	};
	my $edit = {
		name     => 'edit',
		kind     => 'dnsmasq',
		group    => 'dnsmasq',
		item     => '/etc/dnsmasq.conf',
		path     => '/etc/dnsmasq.conf',
		original => "port=0\n",
		content  => "port=0\nconf-file=/etc/dnsmasq-dangernoodle.conf\n",
		summary  => 'edit /etc/dnsmasq.conf',
	};
	my $check = {
		group   => 'dnsmasq',
		summary => 'check the config via dnsmasq --test',
		command => [ '/bin/sh', '-c', 'echo checked' ],
		env     => {},
		check   => 1,
	};
	my $restart = {
		group   => 'dnsmasq',
		summary => 'restart dnsmasq',
		command => [ '/bin/sh', '-c', 'echo restarted' ],
		rerun   => [ '/bin/sh', '-c', 'echo restarted again' ],
		env     => {},
		check   => 1,
	};
	$planned = {
		dry_run => 0,
		missing => 0,
		error   => undef,
		plan    => { skipped => [], steps => [ $write, $edit, $check, $restart ] }
	};
	is( $run->()->{state},                                     'ok',              'done' );
	is( read_file("$tmp/root/etc/dnsmasq-dangernoodle.hosts"), $write->{content}, 'written by the task' );
	is( read_file("$tmp/root/etc/dnsmasq.conf"),               $edit->{content},  'and the main config edited' );
	like( read_file("$tmp/out/stdout"), qr/^restarted$/m, 'restarted' );

	# the check fails, so both are put back
	unlink("$tmp/root/etc/dnsmasq-dangernoodle.hosts");
	write_file( "$tmp/root/etc/dnsmasq.conf", "port=0\n" );
	$check->{command} = [ '/bin/sh', '-c', 'echo bad config; exit 1' ];
	is( $run->()->{state}, 'failed', 'a failed check fails the task' );
	ok( !-e "$tmp/root/etc/dnsmasq-dangernoodle.hosts", 'the new file removed again' );
	is( read_file("$tmp/root/etc/dnsmasq.conf"), "port=0\n", 'the main config put back' );
	unlike( read_file("$tmp/out/stdout"), qr/^restarted$/m, 'not restarted' );
}

done_testing;
