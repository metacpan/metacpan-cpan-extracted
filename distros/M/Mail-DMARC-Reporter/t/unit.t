# Black-box tests of the public methods, written from their POD.  The network,
# the clock, builtins that can fail and database failures are all mocked.
use strict;
use warnings;

use Test::More;

BEGIN {
	foreach my $module (qw(Test::Most Test::Mockingbird Test::Returns Readonly)) {
		eval "require $module; 1"
			or plan(skip_all => "$module is needed for the unit tests");
	}
}

use Test::Most;
use Test::Mockingbird;
use Test::Returns;
use Readonly;

use DBI;
use Errno qw(EACCES EISDIR ENOENT ESPIPE);
use Fcntl qw(LOCK_EX LOCK_SH);
use File::Temp qw(tempdir);
use IO::Uncompress::Gunzip qw(gunzip);
use MIME::Base64 qw(decode_base64);
use Net::DNS;
use Time::Local qw(timegm);
use lib 'lib', 't/lib';
use CleanEnv;

use FakeSendmail qw(fake_sendmail);

# Builtins can only be replaced before the module under test is compiled.
# Each passes through unless a subtest sets its control variable.
our ($fail_flock, $fail_seek_at, $seeks, $now, @flocks);
BEGIN {
	mock_core('flock' => sub {
		my ($call, $fh, $mode) = @_;
		push @flocks, $mode;
		if(defined($fail_flock) && $fail_flock == $mode) {
			$! = Errno::EACCES();
			return 0;
		}
		return $call->($fh, $mode);
	});
	mock_core('seek' => sub {
		my ($call, @args) = @_;
		if(defined($fail_seek_at) && ++$seeks == $fail_seek_at) {
			$! = Errno::ESPIPE();
			return 0;
		}
		return $call->(@args);
	});
	mock_core('time' => sub {
		my $call = shift;
		return $now // $call->();
	});
}

use Mail::DMARC::Reporter;

Readonly::Scalar my $CLASS => 'Mail::DMARC::Reporter';
Readonly::Hash my %config => (
	'day' => '2026-12-28',
	'begin' => 1798416000,
	'noon' => 1798416000 + 43200,
	'org' => 'Example Receiver',
	'email' => 'dmarc@receiver.example',
	'from' => 'noreply@receiver.example',
	'domain' => 'example.org',
	'rua' => 'mailto:rua@example.org',
	'external' => 'mailto:x@third.example',
	'alarm' => 60,
	'exit_status' => 75,
);

# Every documented outcome.  A test removes its entry when it sees it.
my %ledger = map { $_ => 1 } (
	'Usage',
	'db is required',
	'db must be a file name',
	'max_recipients must be a positive whole number',
	'must be a string',
	'not a regular file',
	'db must not contain a semicolon',
	'history path is required',
	'Cannot open',
	'Cannot lock history',
	'Cannot open lock file',
	'Cannot lock lock file',
	'Cannot seek',
	'Cannot read',
	'Cannot import history',
	'org_name is required',
	'email is required',
	'from is required',
	'sendmail is required',
	'contains a control character',
	'email is not a valid address',
	'from is not a valid address',
	'date must be YYYY-MM-DD',
	'Invalid date',
	'Cannot compress report',
	'Cannot store report',
	'Report has no ID',
	'Report has no content',
	'Report has no recipients',
	'Invalid recipient',
	'Report has an invalid header value',
	'Cannot run',
	'sendmail failed',
	'sendmail failed with status',
	'DNS lookup failed',
	'no mailto rua in DMARC record',
	'external rua address not authorized',
	'report size exceeds all rua size limits',
	'result: imported',
	'result: nothing to import',
	'result: pending',
	'result: sent',
	'result: retried',
	'result: previews',
);

# An exception object that tests false, so it describes nothing
{
	package False::Error;
	use overload 'bool' => sub { return 0 }, 'fallback' => 1;
}

# Entries already seen may be seen again; anything else is a typing mistake
my %produced;
sub seen
{
	my $key = shift;
	fail("unknown ledger entry: $key") unless(delete($ledger{$key}) || $produced{$key});
	$produced{$key} = 1;
	return;
}

sub dump_state
{
	my ($label, $value) = @_;
	diag("$label: ", explain($value)) if($ENV{'TEST_VERBOSE'});
	return;
}

# The exact text of a croak, raised from this file
sub croaks
{
	my ($code, $message, $key) = @_;
	throws_ok { $code->() } qr/\A\Q$message\E at \S*unit\.t line \d+\.?\n/, $message;
	seen($key);
	return;
}

sub errno_text
{
	local $! = shift;
	return "$!";
}

my $dir = tempdir(CLEANUP => 1);
my $serial = 0;

sub write_file
{
	my $content = shift;

	my $path = "$dir/file" . ++$serial;
	open(my $fh, '>', $path) or die "Cannot write $path: $!";
	print {$fh} $content;
	close($fh);
	return $path;
}

# A fake sendmail running the given Perl code
sub script
{
	return fake_sendmail("$dir/sendmail" . ++$serial, $_[0]);
}

# Read the whole message, as sendmail does, before answering
my $ok_sendmail = script('my @mail = <STDIN>;');
my $bad_sendmail = script("my \@mail = <STDIN>; exit $config{'exit_status'};");

# What the reason for failing to open a directory is differs between systems
sub directory_error
{
	my $path = shift;
	open(my $fh, '>>', $path) and die "$path was opened";
	return "$!";
}

sub history
{
	my %override = @_;
	my %value = (
		'job' => 'j' . ++$serial, 'received' => $config{'noon'}, 'ipaddr' => '192.0.2.1',
		'from' => $config{'domain'}, 'rua' => $config{'rua'}, 'action' => 2, %override,
	);
	return join('', map { "$_ $value{$_}\n" } grep { defined($value{$_}) }
		qw(job received ipaddr from rua action));
}

# A reporter on its own database file, holding the given history
sub loaded
{
	my @records = @_;
	my $db = "$dir/db" . ++$serial;
	my $reporter = $CLASS->new('db' => $db);
	$reporter->import_history(write_file(join('', @records))) if(@records);
	return wantarray ? ($reporter, $db) : $reporter;
}

sub send_day
{
	my ($reporter, %args) = @_;
	return $reporter->send_reports(
		'date' => $config{'day'}, 'org_name' => $config{'org'}, 'email' => $config{'email'},
		'sendmail' => $ok_sendmail, %args,
	);
}

sub result_ok
{
	my $result = shift;
	dump_state('result', $result);
	returns_ok($result, { 'type' => 'hashref' }, 'returns a hash reference');
	is_deeply([ sort keys %{$result} ], [qw(failed previews sent skipped)], 'with the four documented keys');
	returns_ok($result->{$_}, { 'type' => 'arrayref' }, "$_ is a list") foreach(sort keys %{$result});
	return $result;
}

# Answer DNS from here: an rcode, or a list of TXT strings
sub dns
{
	my $answer = shift;
	return mock_scoped('Net::DNS::Resolver::send' => sub {
		my (undef, $name, $type) = @_;
		my $packet = Net::DNS::Packet->new($name, $type);
		$packet->header->rcode(ref($answer) ? 'NOERROR' : $answer);
		if(ref($answer)) {
			$packet->push('answer', Net::DNS::RR->new(qq{$name 60 IN TXT "$_"})) foreach(@{$answer});
		}
		return $packet;
	});
}

# No test may reach the network by accident
my $no_network = mock_scoped('Net::DNS::Resolver::send' => sub { die "unexpected DNS query\n" });

# Strategy: documented arguments, both messages, and a database that fails
subtest 'new' => sub {
	my $object = $CLASS->new('db' => ':memory:');
	returns_ok($object, { 'type' => 'object' }, 'returns an object');
	isa_ok($object, $CLASS);

	my $db = "$dir/new.sqlite";
	$CLASS->new('db' => $db);
	ok(-e $db, 'the database file is created');
	lives_ok { $CLASS->new('db' => $db) } 'and can be opened again';

	isa_ok($CLASS->new(':memory:'), $CLASS, 'db given by itself');
	isa_ok($CLASS->new({ 'db' => ':memory:' }), $CLASS, 'db given in a hash reference');

	# The rest of this message, and its trace, belong to Params::Get
	throws_ok { $CLASS->new() } qr/\AUsage: \S*${CLASS}::new\b/, 'no arguments';
	seen('Usage');
	croaks(sub { $CLASS->new('db' => '') }, 'db is required', 'db is required');
	croaks(sub { $CLASS->new('db' => [1]) }, 'db must be a file name', 'db must be a file name');
	croaks(sub { $CLASS->new('db' => "a\0b") }, 'db must be a file name', 'db must be a file name');
	croaks(sub { $CLASS->new('db' => ':memory:', 'max_recipients' => 0) },
		'max_recipients must be a positive whole number', 'max_recipients must be a positive whole number');
	croaks(sub { $CLASS->new('db' => 'a;b') }, 'db must not contain a semicolon', 'db must not contain a semicolon');

	my $connect = mock_scoped('DBI::connect' => sub { die "disk on fire\n" });
	throws_ok { $CLASS->new('db' => $db) } qr/\Adisk on fire\n\z/, 'DBI errors are passed on';
};

# Strategy: each result, then each documented failure, checking nothing is kept
subtest 'import_history' => sub {
	my ($reporter, $db) = loaded();
	my $path = write_file(history() . history('ipaddr' => 'nonsense') . "colour blue\n");
	@flocks = ();
	my $count = $reporter->import_history($path);
	returns_ok($count, { 'type' => 'integer', 'min' => 0 }, 'returns a count');
	is($count, 1, 'invalid records and unknown keys are ignored');
	is_deeply(\@flocks, [ LOCK_SH, LOCK_EX ], 'shared history lock, exclusive import lock');
	ok(-e "$db.import.lock", 'the lock file');
	seen('result: imported');
	is($reporter->import_history($path), 0, 'nothing new the second time');
	is($reporter->import_history(write_file(history('action' => undef))), 0, 'an unfinished record waits');
	seen('result: nothing to import');

	croaks(sub { $reporter->import_history() }, 'history path is required', 'history path is required');
	croaks(sub { $reporter->import_history('') }, 'history path is required', 'history path is required');
	croaks(sub { $reporter->import_history("$dir/none") }, "Cannot open $dir/none: " . errno_text(ENOENT), 'Cannot open');
	{
		# A character device that is not the null device
		my $device = '/dev/zero';
		if(-c $device) {
			croaks(sub { $reporter->import_history($device) },
				"Cannot open $device: not a regular file", 'not a regular file');
		} else {
			seen('not a regular file');
		}
	}
	croaks(sub { $reporter->import_history($dir) }, "Cannot open $dir: " . errno_text(EISDIR), 'Cannot open');

	$path = write_file(history());
	{
		local $fail_flock = LOCK_SH;
		croaks(sub { $reporter->import_history($path) }, "Cannot lock $path: " . errno_text(EACCES), 'Cannot lock history');
	}
	{
		local $fail_flock = LOCK_EX;
		croaks(sub { $reporter->import_history($path) }, "Cannot lock $db.import.lock: " . errno_text(EACCES), 'Cannot lock lock file');
	}
	{
		my ($other, $other_db) = loaded();
		mkdir("$other_db.import.lock") or die "mkdir: $!";
		croaks(sub { $other->import_history($path) },
			"Cannot open lock file $other_db.import.lock: " . directory_error("$other_db.import.lock"), 'Cannot open lock file');
	}
	{
		local ($fail_seek_at, $seeks) = (1, 0);
		croaks(sub { $reporter->import_history($path) }, "Cannot seek $path: " . errno_text(ESPIPE), 'Cannot seek');
	}
	{
		# The second seek reads back the end of what was imported
		local ($fail_seek_at, $seeks) = (2, 0);
		throws_ok { $reporter->import_history($path) } qr/\ACannot read \Q$path: @{[ errno_text(ESPIPE) ]}\E at /, 'Cannot read';
		seen('Cannot read');
	}
	{
		# An exception that is false gives no description to pass on
		my $commit = mock_scoped('DBI::db::commit' => sub { die bless({}, 'False::Error') });
		throws_ok { $reporter->import_history($path) } qr/\ACannot import history at /, 'Cannot import history';
		seen('Cannot import history');
	}
	is($reporter->import_history($path), 1, 'after all those failures nothing had been stored');
};

# Strategy: statuses and order, seen only through failing and working sends
subtest 'pending_reports' => sub {
	my $reporter = loaded(
		history('from' => 'b.example', 'rua' => 'mailto:r@b.example'),
		history('from' => 'a.example', 'rua' => 'mailto:r@a.example'),
	);
	is_deeply([ $reporter->pending_reports() ], [], 'empty at first');
	send_day($reporter, 'sendmail' => $bad_sendmail);
	my @rows = $reporter->pending_reports();
	dump_state('rows', \@rows);
	returns_ok(\@rows, { 'type' => 'arrayref' }, 'a list');
	is_deeply([ map { $_->{'domain'} } @rows ], [ 'a.example', 'b.example' ], 'oldest first');
	is_deeply([ map { $_->{'status'} } @rows ], [ 'failed', 'failed' ], 'failed reports');
	is(scalar($reporter->pending_reports()), 2, 'a count in scalar context');
	seen('result: pending');

	send_day($reporter);
	is_deeply([ $reporter->pending_reports() ], [], 'sent reports leave the list');
};

# Strategy: the successful outcomes and the documented fields of each
subtest 'send_reports sends, previews and retries' => sub {
	my $reporter = loaded(history());
	my $preview = result_ok(send_day($reporter, 'dry_run' => 1));
	is_deeply([ grep { !defined($preview->{'previews'}[0]{$_}) }
		qw(domain report_id recipients filename message_count xml) ], [], 'documented preview fields');
	like($preview->{'previews'}[0]{'xml'}, qr{<org_name>$config{'org'}</org_name>}, 'XML text');
	is_deeply($preview->{'sent'}, [], 'a dry run sends nothing');
	is_deeply([ $reporter->pending_reports() ], [], 'and records nothing');
	seen('result: previews');

	my $log = "$dir/args" . ++$serial;
	my $logger = script("open(my \$fh, '>>', '$log') or die; print {\$fh} \"\@ARGV\\n\", <STDIN>;");
	@flocks = ();
	my $result = result_ok(send_day($reporter, 'sendmail' => $logger));
	is($result->{'sent'}[0]{'message_count'}, 1, 'message_count for a new report');
	is($result->{'sent'}[0]{'recipients'}, 'rua@example.org', 'recipients');
	ok(!exists($result->{'sent'}[0]{'retried'}), 'not marked as retried');
	is_deeply(\@flocks, [LOCK_EX], 'an exclusive send lock');
	open(my $fh, '<', $log) or die "Cannot read $log: $!";
	my $mail = do { local $/; <$fh> };
	like($mail, qr/\A-t -f \Q$config{'email'}\E\nFrom: \Q$config{'email'}\E\n/, 'from defaults to email');
	seen('result: sent');
	is_deeply(send_day($reporter)->{'sent'}, [], 'no message is reported twice');

	$reporter = loaded(history());
	my $failed = result_ok(send_day($reporter, 'sendmail' => $bad_sendmail, 'from' => $config{'from'}));
	is($failed->{'failed'}[0]{'error'}, "sendmail failed with status $config{'exit_status'}", 'exit status');
	seen('sendmail failed with status');
	my $retried = send_day($reporter);
	is($retried->{'sent'}[0]{'retried'}, 1, 'retried');
	is($retried->{'sent'}[0]{'report_id'}, $failed->{'failed'}[0]{'report_id'}, 'same report');
	seen('result: retried');
};

# Strategy: a retry must not repeat mail that already arrived
subtest 'send_reports partial delivery' => sub {
	my $reporter = loaded(history('rua' => 'mailto:one@example.org,mailto:two@example.org'));
	my $log = "$dir/partial" . ++$serial;
	my $first_only = script("exit 1 if(grep { /^To: two/ } <STDIN>);\n"
		. "open(my \$fh, '>>', '$log') or die; print {\$fh} \"one\\n\";");
	is(scalar(@{ send_day($reporter, 'sendmail' => $first_only)->{'failed'} }), 1, 'the second fails');
	my $second = script("open(my \$fh, '>>', '$log') or die; print {\$fh} grep { /^To:/ } <STDIN>;");
	send_day($reporter, 'sendmail' => $second);
	open(my $fh, '<', $log) or die "Cannot read $log: $!";
	is_deeply([ <$fh> ], [ "one\n", "To: two\@example.org\n" ], 'only the missing recipient is retried');
};

# Strategy: the defaults for date and sendmail, with a fixed clock
subtest 'send_reports defaults' => sub {
	local $now = $config{'noon'} + 86400;
	my $reporter = loaded(history());
	my $result = $reporter->send_reports('org_name' => $config{'org'}, 'email' => $config{'email'}, 'dry_run' => 1);
	is(scalar(@{ $result->{'previews'} }), 1, 'yesterday is reported');

	# Watch the private delivery step, so that no real mail can be sent
	my $program;
	my $deliver = mock_scoped("${CLASS}::_deliver_report" => sub { $program = $_[2]; return (1) });
	$reporter->send_reports('org_name' => $config{'org'}, 'email' => $config{'email'});
	is($program, '/usr/sbin/sendmail', 'default sendmail');
};

# Strategy: every argument message, exactly
subtest 'send_reports refuses bad arguments' => sub {
	my $reporter = loaded(history());
	foreach my $name (qw(org_name email from sendmail)) {
		croaks(sub { send_day($reporter, $name => '') }, "$name is required", "$name is required");
		croaks(sub { send_day($reporter, $name => "a\nb") }, "$name contains a control character", 'contains a control character');
	}
	croaks(sub { send_day($reporter, 'org_name' => []) }, 'org_name must be a string', 'must be a string');
	croaks(sub { send_day($reporter, 'email' => 'nobody') }, 'email is not a valid address: nobody', 'email is not a valid address');
	croaks(sub { send_day($reporter, 'from' => 'nobody') }, 'from is not a valid address: nobody', 'from is not a valid address');
	croaks(sub { send_day($reporter, 'date' => 'today') }, 'date must be YYYY-MM-DD: today', 'date must be YYYY-MM-DD');
	croaks(sub { send_day($reporter, 'date' => '2026-02-30') }, 'Invalid date: 2026-02-30', 'Invalid date');
	is_deeply([ $reporter->pending_reports() ], [], 'nothing was done');
};

# Strategy: failures thrown part way through a run
subtest 'send_reports failures' => sub {
	my ($reporter, $db) = loaded(history());
	{
		local $fail_flock = LOCK_EX;
		croaks(sub { send_day($reporter) }, "Cannot lock $db.send.lock: " . errno_text(EACCES), 'Cannot lock lock file');
	}
	{
		my ($other, $other_db) = loaded(history());
		mkdir("$other_db.send.lock") or die "mkdir: $!";
		croaks(sub { send_day($other) },
			"Cannot open lock file $other_db.send.lock: " . directory_error("$other_db.send.lock"), 'Cannot open lock file');
	}
	{
		my $gzip = mock_scoped("${CLASS}::gzip" => sub { $Mail::DMARC::Reporter::GzipError = 'no memory'; return 0 });
		croaks(sub { send_day($reporter) }, 'Cannot compress report: no memory', 'Cannot compress report');
	}
	{
		my $commit = mock_scoped('DBI::db::commit' => sub { die bless({}, 'False::Error') });
		throws_ok { send_day($reporter) } qr/\ACannot store report at /, 'Cannot store report';
		seen('Cannot store report');
	}
	is(scalar(@{ send_day($reporter)->{'sent'} }), 1, 'the message was still unreported');
};

# Strategy: delivery errors are returned, never thrown
subtest 'send_reports delivery errors' => sub {
	my ($reporter, $db) = loaded(history());
	{
		local $SIG{'__WARN__'} = sub { };
		my $error = send_day($reporter, 'sendmail' => "$dir/absent")->{'failed'}[0]{'error'};
		if($^O eq 'MSWin32') {
			# Windows may hand an unknown program to cmd.exe, which then fails
			like($error, qr/\A(?:Cannot run |sendmail failed with status )/, 'cannot run');
		} else {
			is($error, "Cannot run $dir/absent: " . errno_text(ENOENT), 'cannot run');
		}
		seen('Cannot run');
	}
	SKIP: {
		# Without signals there is always an exit status to report
		seen('sendmail failed');
		skip('Windows has no signals', 1) if($^O eq 'MSWin32');
		is(send_day($reporter, 'sendmail' => script("kill('KILL', \$\$);"))->{'failed'}[0]{'error'}, 'sendmail failed', 'killed');
	}

	# Damage the stored report in each documented way
	my $dbh = DBI->connect("dbi:SQLite:dbname=$db", '', '', { 'RaiseError' => 1 });
	my ($row) = $reporter->pending_reports();
	foreach my $case (
		[ 'content', '', 'Report has no content' ],
		[ 'recipients', '', 'Report has no recipients' ],
		[ 'recipients', 'junk', 'Invalid recipient: junk', 'Invalid recipient' ],
		[ 'filename', "a\nb", 'Report has an invalid header value' ],
	) {
		my ($column, $value, $error, $key) = @{$case};
		$dbh->do("UPDATE reports SET $column = ?", undef, $value);
		is(send_day($reporter)->{'failed'}[0]{'error'}, $error, $error);
		seen($key // $error);
		$dbh->do("UPDATE reports SET $column = ?", undef, $row->{$column});
	}

	my $pending = mock_scoped("${CLASS}::pending_reports" => sub { return ({ 'domain' => 'd', 'report_id' => 'r' }) });
	is(send_day($reporter)->{'failed'}[0]{'error'}, 'Report has no ID', 'no ID');
	seen('Report has no ID');
};

# Strategy: the three skip reasons and both kinds of DNS answer
subtest 'send_reports skips and DNS' => sub {
	foreach my $case (
		[ '-', 'no mailto rua in DMARC record' ],
		[ 'mailto:rua@example.org!1', 'report size exceeds all rua size limits' ],
		[ $config{'external'}, 'external rua address not authorized' ],
	) {
		my ($rua, $reason) = @{$case};
		my $reporter = loaded(history('rua' => $rua));
		my $answer = dns('NXDOMAIN');
		my $result = result_ok(send_day($reporter, 'dry_run' => 1));
		is_deeply($result->{'skipped'}, [ { 'domain' => $config{'domain'}, 'reason' => $reason } ], $reason);
		is(scalar(@{ send_day($reporter)->{'skipped'} }), 1, 'skipped in a real run');
		is_deeply(send_day($reporter)->{'skipped'}, [], 'and only once');
		seen($reason);
	}

	my $reporter = loaded(history('rua' => $config{'external'}));
	{
		my $answer = dns('SERVFAIL');
		my $failed = result_ok(send_day($reporter))->{'failed'}[0];
		is($failed->{'error'},
			"DNS lookup of $config{'domain'}._report._dmarc.third.example failed: SERVFAIL; run again with date $config{'day'}",
			'DNS failure');
		ok(!exists($failed->{'report_id'}), 'no report was built');
		seen('DNS lookup failed');
	}
	my $answer = dns([ 'v=DMARC1' ]);
	is(scalar(@{ send_day($reporter)->{'sent'} }), 1, 'sent once DNS authorizes it');
};

# One report from one record, with any history lines the caller wants
sub preview
{
	my @lines = @_;
	my $reporter = loaded("job m\nreceived $config{'noon'}\nipaddr 192.0.2.1\nfrom $config{'domain'}\n"
		. join('', map { "$_\n" } @lines) . "action 2\n");
	return send_day($reporter, 'dry_run' => 1);
}

sub element
{
	my ($xml, $path) = @_;
	foreach my $name (split(m{/}, $path)) {
		($xml) = $xml =~ m{<$name>(.*?)</$name>}s;
		return undef unless(defined($xml));
	}
	return $xml;
}

# Strategy: walk the CODE MAPPINGS tables in the POD through the XML
subtest 'send_reports code mappings' => sub {
	my %spf = (0 => 'pass', 2 => 'softfail', 3 => 'neutral', 4 => 'temperror', 5 => 'permerror',
		6 => 'none', 7 => 'fail', 8 => 'fail', 9 => 'permerror', 10 => 'pass', 12 => 'fail', 99 => 'none', 'x' => 'none');
	my %dkim = (%spf, 2 => 'fail', 8 => 'policy');
	foreach my $code (sort keys %spf) {
		my $xml = preview("rua $config{'rua'}", "spf $code", "dkim d.example s $code")->{'previews'}[0]{'xml'};
		is(element($xml, 'auth_results/spf/result'), $spf{$code}, "SPF $code");
		is(element($xml, 'auth_results/dkim/result'), $dkim{$code}, "DKIM $code");
	}

	my %disposition = (0 => 'reject', 1 => 'reject', 2 => 'none', 4 => 'quarantine');
	foreach my $code (sort keys %disposition) {
		my $xml = send_day(scalar(loaded(history('action' => $code))), 'dry_run' => 1)->{'previews'}[0]{'xml'};
		is(element($xml, 'policy_evaluated/disposition'), $disposition{$code}, "action $code");
	}

	foreach my $case (
		# history lines, then p, sp, adkim, aspf, pct, dkim and spf alignment
		[ [], 'none', 'none', 'r', 'r', 100, 'fail', 'fail' ],
		[ [ 'p 114', 'sp 0', 'adkim 115', 'aspf 114', 'pct 50', 'align_dkim 4', 'align_spf 5' ],
			'reject', 'reject', 's', 'r', 50, 'pass', 'fail' ],
		[ [ 'p 113', 'sp 110', 'pct 101' ], 'quarantine', 'none', 'r', 'r', 100, 'fail', 'fail' ],
	) {
		my ($lines, @want) = @{$case};
		my $xml = preview("rua $config{'rua'}", @{$lines})->{'previews'}[0]{'xml'};
		is_deeply([ map { element($xml, $_) } qw(
			policy_published/p policy_published/sp policy_published/adkim policy_published/aspf
			policy_published/pct policy_evaluated/dkim policy_evaluated/spf
		) ], \@want, "published policy: @{$lines}");
	}
};

# Strategy: the address rules in DESCRIPTION, including a receiver's override
subtest 'send_reports recipient rules' => sub {
	foreach my $unit ('', qw(k m g t)) {
		my $result = preview("rua mailto:a\@$config{'domain'}!100000$unit");
		is(scalar(@{ $result->{'previews'} }), 1, "size unit '$unit'");
	}
	is(preview("rua mailto:a\@sub.$config{'domain'}?x=y, https://x.example/")->{'previews'}[0]{'recipients'},
		"a\@sub.$config{'domain'}", 'subdomains need no DNS; other URIs are ignored');

	foreach my $case (
		[ 'v=DMARC1; rua=mailto:y@third.example', 'y@third.example' ],
		[ 'v=DMARC1; rua=mailto:y@other.example', undef ],
		[ 'v=spf1 -all', undef ],
	) {
		my ($record, $want) = @{$case};
		my $answer = dns([$record]);
		my $result = preview("rua $config{'external'}");
		is($result->{'previews'}[0] && $result->{'previews'}[0]{'recipients'}, $want, $record);
	}
};

# Strategy: every method, succeeding and failing, around the caller's state
subtest 'global state is left alone' => sub {
	my $path = write_file(history());
	my $reporter;
	my $keeps = sub {
		my ($label, $code) = @_;
		local $_ = 'keep';
		local $@ = 'earlier error';
		local $? = 3;
		$! = ENOENT;
		alarm($config{'alarm'});
		$code->();
		my @after = ($_, $@, $!+0, $?);
		my $left = alarm(0);
		is_deeply(\@after, [ 'keep', 'earlier error', ENOENT, 3 ], "$label: \$_, \$\@, \$! and \$?");
		SKIP: {
			# alarm() on Windows never says how long is left
			skip('Windows cannot read the alarm', 1) if($^O eq 'MSWin32');
			ok($left > 0 && $left <= $config{'alarm'}, "$label: the alarm is still set");
		}
	};
	$keeps->('new', sub { $reporter = $CLASS->new('db' => "$dir/global") });
	$keeps->('import_history', sub { $reporter->import_history($path) });
	$keeps->('send_reports', sub { send_day($reporter, 'sendmail' => $bad_sendmail) });
	$keeps->('pending_reports', sub { $reporter->pending_reports() });
};

restore_all();
is_deeply([ sort keys %ledger ], [], 'every documented outcome was produced')
	or diag('untested: ', join(', ', sort keys %ledger));
done_testing();
