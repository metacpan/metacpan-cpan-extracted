#!/usr/bin/env perl
# t/backends.t -- the Log::Abstraction::Backend objects that new() builds

use strict;
use warnings;

use Data::Dumper;
use Test::Mockingbird;
use Test::Most;

use Log::Abstraction;

# The classes of a logger's backends, in the order they get a message
sub classes {
	my ($log) = @_;
	return [ map { (my $c = ref($_)) =~ s/^Log::Abstraction::Backend:://; $c } @{$log->{_backends}} ];
}

subtest 'new() builds one backend per destination, in order' => sub {
	open(my $fd, '>', \my $buffer) or die $!;
	my $log = Log::Abstraction->new(
		logger => {
			fd       => $fd,
			array    => [],
			file     => 'x.log',
			sendmail => { to => 'ops@example.com' },
		},
		file => 'y.log',
	);
	is_deeply(classes($log), [qw(File Array Sendmail Fd File)], 'logger hash, then the top-level file');

	is_deeply(classes(Log::Abstraction->new(logger => sub { })), ['Code'], 'code reference');
	is_deeply(classes(Log::Abstraction->new(logger => [])), ['Array'], 'array reference');
	is_deeply(classes(Log::Abstraction->new('some.log')), ['File'], 'path');
	is_deeply(classes(Log::Abstraction->new(array => [], fd => $fd)), [qw(Array Fd)], 'top-level array and fd');
	is_deeply(classes(Log::Abstraction->new(logger => [], array => [])), ['Array'],
		'a top-level array is not used when there is a logger');
	isa_ok($_, 'Log::Abstraction::Backend') for @{$log->{_backends}};
};

subtest 'the syslog hash is not changed' => sub {
	my @sock;
	my $g1 = mock_scoped 'Sys::Syslog::setlogsock' => sub { push @sock, $_[0] };
	my $g2 = mock_scoped 'Sys::Syslog::openlog' => sub { 1 };
	my $g3 = mock_scoped 'Sys::Syslog::syslog' => sub { 1 };
	my $g4 = mock_scoped 'Sys::Syslog::closelog' => sub { 1 };

	my $syslog = { facility => 'local3', server => 'loghost', level => 'error', format => '%message%' };
	my $copy = { %{$syslog} };
	{
		my $log = Log::Abstraction->new(logger => { syslog => $syslog }, script_name => 'test');
		$log->error('one');
		$log->error('two');
	}
	is_deeply($syslog, $copy, 'facility, level, format and server are all still there')
		or diag(Dumper($syslog));
	is(scalar(@sock), 1, 'setlogsock called once');
	is_deeply($sock[0], { host => 'loghost' }, 'with server renamed host');

	# So the same hash can be used again, with the same result
	@sock = ();
	my @sent;
	my $g5 = mock_scoped 'Sys::Syslog::syslog' => sub { push @sent, [ @_ ] };
	my $log = Log::Abstraction->new(logger => { syslog => $syslog }, script_name => 'test');
	$log->warn('dropped');
	$log->error('kept');
	is_deeply(\@sent, [ [ 'err|local3', '%s', 'kept' ] ], 'second logger has the level and facility');
};

subtest 'new() reports what used to fail at the first message' => sub {
	throws_ok(sub { Log::Abstraction->new(logger => { nothing => 1 }) },
		qr/the logger hash has none of the keys/, 'logger hash without a backend');
	throws_ok(sub { Log::Abstraction->new(logger => \'string') },
		qr/the logger can't be a SCALAR reference/, 'scalar reference');
	throws_ok(sub { Log::Abstraction->new(logger => \*STDERR) },
		qr/the logger can't be a GLOB reference/, 'glob reference');
};

subtest 'a clone has its own backends' => sub {
	my (@a, @b);
	my $log = Log::Abstraction->new(logger => \@a, level => 'debug');
	my $clone = $log->new(logger => \@b);
	isnt($clone->{_backends}, $log->{_backends}, 'not shared');
	$log->info('parent');
	$clone->info('clone');
	is_deeply([ map { $_->{message} } @a ], ['parent'], 'parent logs to its array');
	is_deeply([ map { $_->{message} } @b ], ['clone'], 'clone logs to the new one');

	throws_ok(sub { $log->new(logger => \'x') }, qr/can't be a SCALAR reference/, 'clone with a bad logger croaks');
};

subtest 'an object not made by new() builds its backends when needed' => sub {
	my @array;
	my $bare = bless { level => 7, messages => [], logger => \@array }, 'Log::Abstraction';
	$bare->info('hello');
	is_deeply(\@array, [ { level => 'info', message => 'hello' } ], 'logged');
};

subtest 'backend carps point at the caller' => sub {
	my @warnings;
	local $SIG{__WARN__} = sub { push @warnings, @_ };
	my $g = mock_scoped 'Sys::Syslog::openlog' => sub { 1 };
	my $g2 = mock_scoped 'Sys::Syslog::syslog' => sub { die "down\n" };
	my $g3 = mock_scoped 'Sys::Syslog::closelog' => sub { 1 };
	my $log = Log::Abstraction->new(logger => { syslog => {} }, script_name => 'test');
	my $line = __LINE__; $log->warn('x');
	like($warnings[0], qr/syslog failed: down/, 'carped');
	like($warnings[0], qr/at \Q${\ __FILE__}\E line $line\b/, 'from the logging call');
};

subtest 'a syslog failure goes to the other backends' => sub {
	my (@array, @warnings, $up);
	my $dead = sub { die "no connection to syslog available\n\t- udp connect: nobody listening at Syslog.pm line 659.\n\tfoo() called at x line 1\n" };
	my $g = mock_scoped 'Sys::Syslog::openlog' => sub { 1 };
	my $g2 = mock_scoped 'Sys::Syslog::syslog' => sub { $dead->() unless($up) };
	my $g3 = mock_scoped 'Sys::Syslog::closelog' => sub { 1 };
	my $g4 = mock_scoped 'Sys::Syslog::setlogsock' => sub { 1 };
	# As hostile as a program can be
	local $SIG{__WARN__} = sub { push @warnings, @_; die @_ };
	local $SIG{__DIE__} = sub { fail("__DIE__ handler called: @_") };

	my $log = Log::Abstraction->new(
		logger => { array => \@array, syslog => { type => 'udp', host => 'loghost' } },
		script_name => 'test',
	);
	lives_ok(sub { $log->warn('first') }, 'the program carries on');
	$log->warn('second');

	my $report = 'syslog failed: no connection to syslog available - udp connect: nobody listening'
		. ' (could not reach the syslog daemon using host=loghost, type=udp, facility local0)';
	is_deeply(\@array, [
		{ level => 'warn', message => 'first' },
		{ level => 'error', message => $report },
		{ level => 'warn', message => 'second' },
	], 'reported once, to the other backend');
	is_deeply(\@warnings, [], 'no carp');

	$up = 1;
	@array = ();
	$log->warn('works');
	is_deeply(\@array, [
		{ level => 'warn', message => 'works' },
		{ level => 'warn', message => 'syslog working again: 2 message(s) were not delivered' },
	], 'the number lost is reported on recovery');

	$up = 0;
	@array = ();
	$log->warn('again');
	is($array[-1]{'message'}, $report, 'reported again after a success');
};

subtest 'nothing about a failure stops the program' => sub {
	{ package Local::Unprintable; use overload '""' => sub { die "no string\n" }, bool => sub { 1 } }
	local $SIG{__WARN__} = sub { die @_ };
	local $SIG{__DIE__} = sub { };
	my @array;

	my $log = Log::Abstraction->new(logger => sub { die bless({}, 'Local::Unprintable') }, array => \@array);
	my $top = Log::Abstraction->new(logger => sub { die bless({}, 'Local::Unprintable') });
	lives_ok(sub { $top->warn('x') }, 'an exception that cannot be stringified');
	like($top->messages()->[-1]{'message'}, qr/^code logger failed: an unprintable Local::Unprintable/, 'is described');

	open my $closed, '>', \my $buffer;
	close $closed;
	lives_ok(sub { Log::Abstraction->new(fd => $closed)->warn('x') }, 'a closed fd');

	my $g = mock_scoped 'Log::Abstraction::Backend::Journald::_send' => sub { die "gone\n" };
	lives_ok(sub { Log::Abstraction->new(logger => { journald => {} })->warn('x') }, 'journald carp');

	{ package Local::BadDispatch; sub new { bless {}, shift } sub log { die "broke\n" } }
	lives_ok(sub { Log::Abstraction->new(logger => { log_dispatch => Local::BadDispatch->new() })->warn('x') },
		'Log::Dispatch carp');
};

subtest 'a CODE logger recovering says how many were lost' => sub {
	my $down = 1;
	my @got;
	local $SIG{__WARN__} = sub { };
	my $file = '';
	open my $fh, '>', \$file;
	my $log = Log::Abstraction->new(logger => sub { die "down\n" if($down); push @got, $_[0] }, fd => { fd => $fh, format => '%level% %message%' });
	$log->error($_) for 1..3;
	$down = 0;
	$log->error(4);
	like($file, qr/\nWARN code logger working again: 3 message\(s\) were not delivered\n/, 'counted');
};

subtest 'setlogsock and openlog failures are trapped too' => sub {
	for my $function (qw(setlogsock openlog)) {
		my @array;
		my $g = mock_scoped 'Sys::Syslog::setlogsock' => sub { 1 };
		my $g2 = mock_scoped 'Sys::Syslog::openlog' => sub { 1 };
		my $g3 = mock_scoped "Sys::Syslog::$function" => sub { die "$function broke\n" };
		my $log = Log::Abstraction->new(logger => { array => \@array, syslog => { type => 'udp' } }, script_name => 'test');
		lives_ok(sub { $log->error('x') }, "$function died quietly");
		like($array[-1]{'message'}, qr/^syslog failed: $function broke /, 'and was reported');
	}
};

subtest 'a dying CODE or object logger does not reach the program' => sub {
	package Local::Dies { sub new { bless {}, shift } sub error { die "object broke\n" } }
	for my $case ([ sub { die "code broke\n" }, 'code logger failed: code broke' ],
		[ Local::Dies->new(), 'Local::Dies logger failed: object broke' ]) {
		my ($logger, $report) = @{$case};
		my ($file, @warnings) = ('');
		open my $fh, '>', \$file;
		local $SIG{__WARN__} = sub { push @warnings, @_ };
		local $SIG{__DIE__} = sub { fail("__DIE__ handler called: @_") };
		my $log = Log::Abstraction->new(logger => $logger, fd => { fd => $fh, format => '%message%' });
		lives_ok(sub { $log->error('one'); $log->error('two') }, 'the program carries on');
		is($file, "one\n$report\ntwo\n", 'other backends get both messages and one report');
		is_deeply(\@warnings, [], 'no carp');
	}
};

subtest 'syslog failure report: nowhere to go, redaction, clones' => sub {
	my (@warnings, @array);
	my $g = mock_scoped 'Sys::Syslog::openlog' => sub { 1 };
	my $g2 = mock_scoped 'Sys::Syslog::syslog' => sub { die "secret down\n" };
	my $g3 = mock_scoped 'Sys::Syslog::closelog' => sub { 1 };
	my $g4 = mock_scoped 'Sys::Syslog::setlogsock' => sub { 1 };
	local $SIG{__WARN__} = sub { push @warnings, @_ };

	# The only other backend's level filters the report out
	my $log = Log::Abstraction->new(logger => { syslog => {}, array => { array => \@array, level => 'alert' } },
		level => 'info', script_name => 'test');
	$log->info('x');
	like($warnings[0], qr/syslog failed: secret down/, 'carped instead');

	# A misconfigured backend is carped about, as is the failure itself
	@warnings = ();
	$log = Log::Abstraction->new(
		logger => { syslog => {}, sendmail => { to => 'a\@example.com', host => 'bad host', level => 'error' } },
		level => 'info', script_name => 'test');
	lives_ok(sub { $log->info('x') }, 'does not die');
	like("@warnings", qr/couldn't report that failure: .*Invalid SMTP host/s, 'says why');
	like("@warnings", qr/syslog failed: secret down/, 'and what');

	$log = Log::Abstraction->new(logger => { syslog => { type => [ 'udp', 'tcp' ], timeout => 9 }, array => \@array },
		redact => 'secret', script_name => 'test');
	@array = ();
	$log->warn('x');
	like($array[-1]{'message'}, qr/^syslog failed: \[REDACTED\] down .*using type=udp\/tcp,/, 'redacted; list of types');
	unlike($array[-1]{'message'}, qr/timeout/, 'only where the daemon is, not other settings');

	@array = ();
	$log->new()->warn('y');
	like($array[-1]{'message'}, qr/^syslog failed/, 'a clone reports its own');
};

subtest 'syslog gets UTF-8' => sub {
	my @sent;
	my $g = mock_scoped 'Sys::Syslog::openlog' => sub { 1 };
	my $g2 = mock_scoped 'Sys::Syslog::syslog' => sub { push @sent, $_[-1] };
	my $g3 = mock_scoped 'Sys::Syslog::closelog' => sub { 1 };
	Log::Abstraction->new(logger => { syslog => {} }, script_name => 'test')->warn("caf\x{2713}");
	is($sent[0], "caf\xe2\x9c\x93", 'encoded');
};

subtest 'clones are validated like new()' => sub {
	my $log = Log::Abstraction->new(logger => []);
	for my $case (
		[ { max_messages => 'abc' }, qr/max_messages must be/ ],
		[ { logger => { nothing => 1 } }, qr/has none of the keys/ ],
		[ { logger => { sendmail => {} } }, qr/needs a 'to' address/ ],
		[ { logger => { array => { array => [], level => 'bogus' } } }, qr/invalid array level/ ],
		[ { level => 'bogus' }, qr/invalid syslog level/ ],
		[ { logger => $log }, qr/needless indirection/ ],
	) {
		throws_ok(sub { $log->new(%{$case->[0]}) }, $case->[1], "refused: $case->[1]");
	}
	is($log->new(level => undef)->level(), $log->level(), 'an undef level keeps the parent\'s');
	is($log->new(level => 'DEBUG')->level(), 7, 'level names are case-insensitive');
	ok(defined($log->new(logger => { syslog => {} })->{'script_name'}), 'a clone adding syslog gets a script_name');
};

subtest 'Log::Abstraction::Backend itself' => sub {
	throws_ok(sub { Log::Abstraction::Backend->new()->emit() }, qr/emit\(\) is not implemented/,
		'emit must be overridden');
	my $backend = Log::Abstraction::Backend->new(format => '%message%');
	is($backend->text({ render => sub { "rendered $_[0]" } }, 'plain'), 'rendered %message%', 'text uses the format');
	is(Log::Abstraction::Backend->new()->text({}, 'plain'), 'plain', 'or the default');
};

done_testing();
