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
use System::InvAndConf::Logging::Config;
use System::Tasks;

my $U = 'System::Tasks::UnitConfig';
my $C = {
	plan   => sub { return $U->can('plan')->( unit => 'logging', @_ ) },
	report => $U->can('report'),
};

my $error_of = sub {
	my ($code) = @_;
	return eval { $code->(); 1 } ? '' : $EVAL_ERROR;
};

# reading
is( $C->{plan}->( details => {} )->{missing}, 1, 'no config' );
# what the library's own check says, so its wording can change
my $bad_logging = { remote => [ { host => 'log1', protocol => 'tls' } ] };
is( $error_of->( sub { $C->{plan}->( details => { config => $bad_logging } ) } ),
	'config is not valid, ' . join( ', ', System::InvAndConf::Logging::Config->check_config($bad_logging) ) . "\n",
	'checked' );

# planning, with facts given
my $facts = {
	os      => 'freebsd',
	root    => 1,
	daemon  => 'syslogd',
	rotator => 'newsyslog',
	init    => 'rc',
	main    => { syslogd => "include /etc/syslog.d\n", newsyslog => "<include> /etc/newsyslog.conf.d/*\n" },
	dropins => {},
};
my $plan
	= $C->{plan}->( details => { config => { remote => [ { host => 'log1' } ] } }, facts => $facts );
is( $plan->{error}, undef, 'planned' );
is_deeply( [ map { $_->{summary} } @{ $plan->{plan}{steps} } ],
	[ 'write /etc/syslog.d/dangernoodle.conf', 'restart service syslogd restart' ], 'steps' );
is( System::Tasks::plan_failed($plan), 0, 'nothing refused' );
$plan = $C->{plan}->(
	details => { config => { remote => [ { host => 'log1', protocol => 'tcp' } ], journald => {} } },
	facts   => $facts
);
is( System::Tasks::plan_failed($plan), 1, 'TCP on syslogd fails it' );
like( $C->{report}->( $plan, [] ), qr/^remote: FreeBSD's syslogd only sends over UDP$/m, 'refusal reported' );
like( $C->{report}->( $plan, [] ), qr/^journald: journald is not running$/m,             'each part' );
$plan = $C->{plan}->( details => { config => { remote => [] }, dry_run => 1 }, facts => $facts );
like(
	$C->{report}->($plan),
	qr/\Adry run, nothing was changed\nwould write \/etc\/syslog.d\/dangernoodle.conf\n/,
	'dry run report'
);
is( $C->{report}->( { unit => 'logging', missing => 1 } ), "no logging config given, nothing to do\n", 'missing' );

# running, the drop-in written for real, the check and restart stand ins
{
	my $tmp = tempdir( CLEANUP => 1 );
	make_path("$tmp/root/etc/rsyslog.d");
	local $System::InvAndConf::Util::ROOT = "$tmp/root";
	no warnings qw(redefine once);
	my $planned;
	local *System::Tasks::UnitConfig::plan = sub { return $planned };
	my $run = sub {
		return System::Tasks->new( tmp_dir => "$tmp/tmp" )->run(
			task       => { id => 9, job_type => 'logging_config', job_details => {}, run_timeout => 60 },
			output_dir => "$tmp/out",
		);
	};
	my $write = {
		name    => 'write',
		kind    => 'file',
		group   => 'remote',
		item    => 'remote',
		path    => '/etc/rsyslog.d/50-dangernoodle.conf',
		content => "*.* \@log1\n",
		summary => 'write /etc/rsyslog.d/50-dangernoodle.conf',
	};
	my $check = {
		group   => 'remote',
		summary => 'check it via rsyslogd -N1',
		command => [ '/bin/sh', '-c', 'echo checked' ],
		env     => {},
		check   => 1,
	};
	my $restart = {
		group   => 'remote',
		summary => 'restart',
		command => [ '/bin/sh', '-c', 'echo restarted' ],
		rerun   => [ '/bin/sh', '-c', 'echo restarted again' ],
		env     => {},
		check   => 1,
	};
	$planned = {
		dry_run => 0,
		missing => 0,
		error   => undef,
		plan    => { skipped => [], steps => [ $write, $check, $restart ] }
	};
	is( $run->()->{state},                                         'ok',           'done' );
	is( read_file("$tmp/root/etc/rsyslog.d/50-dangernoodle.conf"), "*.* \@log1\n", 'written by the task' );
	like( read_file("$tmp/out/stdout"), qr/^restarted$/m, 'restarted' );

	# the check fails, so the drop-in is taken back out
	unlink("$tmp/root/etc/rsyslog.d/50-dangernoodle.conf");
	$check->{command} = [ '/bin/sh', '-c', 'echo bad config; exit 1' ];
	is( $run->()->{state}, 'failed', 'a failed check fails the task' );
	ok( !-e "$tmp/root/etc/rsyslog.d/50-dangernoodle.conf", 'removed again' );
	unlike( read_file("$tmp/out/stdout"), qr/^restarted$/m, 'not restarted' );
}

done_testing;
