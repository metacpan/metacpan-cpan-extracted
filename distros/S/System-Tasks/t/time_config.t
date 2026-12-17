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
use System::InvAndConf::Time::Config;
use System::Tasks;

my $U = 'System::Tasks::UnitConfig';
my $C = {
	plan   => sub { return $U->can('plan')->( unit => 'time', @_ ) },
	report => $U->can('report'),
};

my $error_of = sub {
	my ($code) = @_;
	return eval { $code->(); 1 } ? '' : $EVAL_ERROR;
};

# reading
is( $C->{plan}->( details => {} )->{missing}, 1, 'no config' );
like( $error_of->( sub { $C->{plan}->( details => { config => [] } ) } ), qr/config is not a hash/, 'bad JSON' );
# what the library's own check says, so its wording can change
my $bad_time = { daemon => 'ntpdate' };
is( $error_of->( sub { $C->{plan}->( details => { config => $bad_time } ) } ),
	'config is not valid, ' . join( ', ', System::InvAndConf::Time::Config->check_config($bad_time) ) . "\n",
	'checked' );

# planning, with facts given
my $chrony_conf = "pool 2.debian.pool.ntp.org iburst\ndriftfile /var/lib/chrony/chrony.drift\n";
my $facts       = {
	os      => 'linux',
	root    => 1,
	systemd => 1,
	zone    => { timezone => 'UTC', rtc_local => 0 },
	daemon  => 'chrony',
	states  => {
		chrony    => { name => 'chrony',    service => 'chrony.service',            running => 1, enabled => 1 },
		timesyncd => { name => 'timesyncd', service => 'systemd-timesyncd.service', running => 0, enabled => 0 },
	},
	configs => {
		chrony    => { path => '/etc/chrony/chrony.conf',                         text => $chrony_conf },
		timesyncd => { path => '/etc/systemd/timesyncd.conf.d/dangernoodle.conf', text => undef },
	},
};
my $plan = $C->{plan}->( details => { config => { pools => ['pool.example.com'] } }, facts => $facts );
is( $plan->{error}, undef, 'planned' );
is_deeply( [ map { $_->{summary} } @{ $plan->{plan}{steps} } ],
	[ 'set the servers in /etc/chrony/chrony.conf', 'restart chrony.service' ], 'steps' );
$plan = $C->{plan}->( details => { config => { daemon => 'timesyncd' } }, facts => $facts );
is( System::Tasks::plan_failed($plan), 1, 'switching refused without allow_daemon_change' );
like(
	$C->{report}->( $plan, [] ),
	qr/^daemon timesyncd: would start systemd-timesyncd.service and stop chrony.service, which needs allow_daemon_change$/m,
	'refusal reported'
);
$plan = $C->{plan}->(
	details => { config => { daemon => 'timesyncd', allow_daemon_change => 1 }, dry_run => 1 },
	facts   => $facts
);
is( System::Tasks::plan_failed($plan), 0, 'switching with allow_daemon_change' );
is(
	$C->{report}->($plan),
	"dry run, nothing was changed\nwould enable and start systemd-timesyncd.service\nwould stop and disable chrony.service\n",
	'dry run report'
);

# running, the config written for real, the restart a stand in
{
	my $tmp = tempdir( CLEANUP => 1 );
	make_path("$tmp/root/etc/chrony");
	write_file( "$tmp/root/etc/chrony/chrony.conf", $chrony_conf );
	local $System::InvAndConf::Util::ROOT = "$tmp/root";
	no warnings qw(redefine once);
	my $planned;
	local *System::Tasks::UnitConfig::plan = sub { return $planned };
	my $run = sub {
		return System::Tasks->new( tmp_dir => "$tmp/tmp" )->run(
			task       => { id => 8, job_type => 'time_config', job_details => {}, run_timeout => 60 },
			output_dir => "$tmp/out",
		);
	};
	my $edit = {
		name     => 'edit',
		kind     => 'servers',
		item     => 'chrony',
		group    => 'servers',
		path     => '/etc/chrony/chrony.conf',
		original => $chrony_conf,
		content  => "server ntp1.example.com iburst\ndriftfile /var/lib/chrony/chrony.drift\n",
		summary  => 'set the servers in /etc/chrony/chrony.conf',
	};
	my $restart = {
		name    => 'restart',
		kind    => 'daemon',
		summary => 'restart chrony.service',
		command => [ '/bin/sh', '-c', 'echo restarted' ],
		env     => {},
		needs   => 'servers',
	};
	$planned = { dry_run => 0, missing => 0, error => undef, plan => { skipped => [], steps => [ $edit, $restart ] } };
	is( $run->()->{state}, 'ok', 'done' );
	like(
		read_file("$tmp/root/etc/chrony/chrony.conf"),
		qr/^server ntp1.example.com iburst$/m,
		'config written by the task'
	);
	like( read_file("$tmp/out/stdout"), qr/^restarted$/m, 'restarted' );

	# the config changed since the plan, so it is not restarted
	is( $run->()->{state}, 'failed', 'a failed config write fails the task' );
	unlike( read_file("$tmp/out/stdout"), qr/^restarted$/m, 'not restarted after a failed write' );
	like(
		read_file("$tmp/out/stderr"),
		qr/not done, as servers, which it needs, failed: restart chrony.service/,
		'saying why'
	);
}

done_testing;
