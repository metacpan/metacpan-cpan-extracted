#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Test::More;
use Monitoring::Sneck::DangerNoodle::Agent::Inventory;
use System::InvAndConf::Logging;

my $facts = {
	os      => 'freebsd',
	root    => 1,
	daemon  => 'syslogd',
	rotator => 'newsyslog',
	init    => 'rc',
	main    => { syslogd => "include /etc/syslog.d\n", newsyslog => "<include> /etc/newsyslog.conf.d/*\n" },
	dropins => {},
};

# inventory
{
	my $report = Monitoring::Sneck::DangerNoodle::Agent::Inventory::report(
		{ logging => System::InvAndConf::Logging->collect( facts => { %{$facts}, dropins => {} } ) } );
	is_deeply(
		$report->{logging},
		[ { syslog_daemon => 'syslogd', rotator => 'newsyslog', managed => {}, journald => undef } ],
		'logging reported'
	);
	$report = Monitoring::Sneck::DangerNoodle::Agent::Inventory::report(
		{ skipped => ['logging'], errors => { logging => 'ps failed' } } );
	ok( scalar( grep { $_ eq 'logging' } @{ $report->{skipped} } ), 'skipped when it can not be read' );
	is( $report->{system}{raw}{errors}{logging}, 'ps failed', 'with why' );
}

done_testing;
