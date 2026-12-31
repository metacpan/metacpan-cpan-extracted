# White-box tests of every function in Mail::DMARC::Reporter.  Each subtest
# replaces the collaborators of the function under test, so that a failure
# points at one function.  Most cases try to break it.
use strict;
use warnings;

use Test::More;

BEGIN {
	# The mail host may not have the test-only modules
	foreach my $module (qw(Test::Most Test::Mockingbird Test::Returns Test::Memory::Cycle Readonly)) {
		eval "require $module; 1"
			or plan(skip_all => "$module is needed for the function tests");
	}
}

use Test::Most;
use Test::Mockingbird;
use Test::Returns;
use Test::Memory::Cycle;
use Readonly;

use Cwd qw(getcwd);
use Digest::MD5 qw(md5_hex);
use Errno qw(EISDIR ENOENT);
use File::Temp qw(tempdir);
use Net::DNS;
use Scalar::Util qw(weaken);
use lib 'lib', 't/lib';
use CleanEnv;

use FakeSendmail qw(fake_sendmail);

use Mail::DMARC::Reporter;

Readonly::Scalar my $CLASS => 'Mail::DMARC::Reporter';
Readonly::Hash my %config => (
	'day' => '2026-12-28',
	'begin' => 1798416000,
	'end' => 1798502400,
	'domain' => 'example.org',
	'external' => 'third.example',
	'address' => 'rua@example.org',
	'from' => 'noreply@receiver.example',
	'email' => 'dmarc@receiver.example',
	'org' => 'Example Receiver',
	'ip' => '192.0.2.1',
	'huge' => '9' x 30,
	'tail' => 256,
);

my $dir = tempdir(CLEANUP => 1);
my $files = 0;

# Show internal state only when asked
sub dump_state
{
	my ($label, $value) = @_;
	diag("$label: ", explain($value)) if($ENV{'TEST_VERBOSE'});
	return;
}

sub write_file
{
	my $content = shift;

	my $path = "$dir/file" . ++$files;
	open(my $fh, '>', $path) or die "Cannot write $path: $!";
	binmode($fh);
	print {$fh} $content;
	close($fh);
	return $path;
}

sub reporter
{
	my %args = @_;
	return $CLASS->new('db' => ':memory:', 'resolver' => bless({}, 'Fake::Unused'), %args);
}

sub scalar_of
{
	my ($object, $sql, @bind) = @_;
	my ($value) = $object->{'_dbh'}->selectrow_array($sql, undef, @bind);
	return $value;
}

sub record
{
	my %override = @_;
	return {
		'job' => 'j1', 'from' => $config{'domain'}, 'ipaddr' => $config{'ip'},
		'received' => $config{'begin'} + 1, %override,
	};
}

# A report as it is after _build_report and _store_report
sub report
{
	my %override = @_;
	return {
		'id' => 1, 'domain' => $config{'domain'}, 'report_id' => 'r1',
		'filename' => 'a!b!1!2.xml.gz', 'from_addr' => $config{'from'},
		'email' => $config{'email'}, 'recipients' => $config{'address'},
		'content' => 'QUJD', 'period_begin' => 1, 'period_end' => 2,
		'org_name' => $config{'org'}, %override,
	};
}

sub target
{
	my ($address, $limit) = @_;
	return { 'address' => $address, 'limit' => $limit };
}

# A resolver giving one canned reply: a list of TXT strings or an rcode
{
	package Fake::Resolver;

	sub new { my ($class, $answer) = @_; return bless { 'answer' => $answer, 'asked' => [] }, $class }
	sub errorstring { return 'query timed out' }

	sub send
	{
		my ($self, $name, $type) = @_;
		push @{$self->{'asked'}}, $name;
		my $answer = $self->{'answer'};
		return undef unless(defined($answer));
		my $packet = Net::DNS::Packet->new('a.example', $type);
		$packet->header->rcode(ref($answer) ? 'NOERROR' : $answer);
		if(ref($answer)) {
			$packet->push('answer', Net::DNS::RR->new(qq{a.example 60 IN TXT "$_"})) foreach(@$answer);
		}
		return $packet;
	}
}

# A stand-in for a path object such as Path::Tiny
{
	package Local::Path;
	use overload '""' => sub { return $_[0]->{'name'} }, 'fallback' => 1;
}

# Strategy: hostile constructor arguments, then a failing database
subtest 'new' => sub {
	# With nothing to go on, Params::Get reports how to call new()
	throws_ok { $CLASS->new() } qr/\AUsage: \S*${CLASS}::new\b/, 'no arguments are refused';
	foreach my $case (['undef', [ 'db' => undef ]], ['empty', [ 'db' => '' ]]) {
		throws_ok { $CLASS->new(@{$case->[1]}) } qr/\Adb is required at /, "$case->[0] db is refused";
	}

	foreach my $ref ([1], \'name', sub { }, bless({}, 'No::Stringification')) {
		throws_ok { $CLASS->new('db' => $ref) } qr/\Adb must be a file name at /, ref($ref) . ' is refused';
	}
	{
		# Keep the file that this makes out of the source tree
		my $path = bless({ 'name' => "$dir/object.db" }, 'Local::Path');
		lives_ok { $CLASS->new('db' => $path) } 'an object with a name is accepted';
		ok(-e "$dir/object.db", 'and used as the file name');
	}
	{
		my $start = getcwd();
		chdir($dir) or die "chdir: $!";
		lives_ok { $CLASS->new('db' => '0') } 'a database may be called 0';
		ok(-e "$dir/0", 'and is made');
		chdir($start) or die "chdir: $!";
	}

	my $connect = mock_scoped('DBI::connect' => sub { die "no database\n" });
	throws_ok { $CLASS->new('db' => 'x', 'resolver' => {}) } qr/\Ano database\n\z/, 'a connection failure is passed on';
	undef $connect;

	my $schema = mock_scoped("${CLASS}::_create_schema" => sub { die "no schema\n" });
	throws_ok { reporter() } qr/\Ano schema\n\z/, 'a schema failure is passed on';
	undef $schema;

	throws_ok { $CLASS->new('db' => "$dir/no/such/dir/db", 'resolver' => {}) }
		qr/unable to open database/, 'an unusable path is an error';

	my $made = 0;
	my $dns = mock_scoped('Net::DNS::Resolver::new' => sub { $made++; return 'stub' });
	is($CLASS->new('db' => ':memory:')->{'resolver'}, 'stub', 'a resolver is made by default');
	is($made, 1, 'once');
	undef $dns;

	# DSN punctuation in a file name must not change which file is opened
	throws_ok { $CLASS->new('db' => "$dir/odd;name=1", 'resolver' => {}) }
		qr/\Adb must not contain a semicolon at /, 'a semicolon is refused';
	ok(!-e "$dir/odd", 'and no other file is made');
	$CLASS->new('db' => "$dir/a=b.sqlite", 'resolver' => {});
	ok(-e "$dir/a=b.sqlite", 'a path with = is used as given');

	my $object = reporter();
	returns_ok($object, { 'type' => 'object' }, 'returns an object');
	is(scalar_of($object, 'PRAGMA foreign_keys'), 1, 'foreign keys are on');
	memory_cycle_ok($object, 'no reference cycle');
	my $weak = $object;
	weaken($weak);
	undef $object;
	ok(!defined($weak), 'the object is freed');
};

# Strategy: old database layouts, repeated runs and a failing statement
subtest '_create_schema and _ensure_column' => sub {
	my $object = reporter();
	lives_ok { $object->_create_schema() } 'creating twice is harmless';

	$object->{'_dbh'}->do('CREATE TABLE old (a TEXT)');
	is($object->_ensure_column('old', 'b', 'TEXT'), undef, 'returns nothing');
	lives_ok { $object->_ensure_column('old', 'b', 'TEXT') } 'an existing column is left alone';
	lives_ok { $object->{'_dbh'}->do('SELECT a, b FROM old') } 'the column was added';

	throws_ok { $object->_ensure_column('absent', 'b', 'TEXT') } qr/no such table/, 'a missing table is an error';
	throws_ok { $object->_ensure_column('old', 'c', 'TEXT PRIMARY KEY') } qr/PRIMARY KEY/, 'a bad definition is an error';

	my @asked;
	my $spy = mock_scoped("${CLASS}::_ensure_column" => sub { shift; push @asked, "$_[0].$_[1]" });
	$object->_create_schema();
	is_deeply(\@asked, [ 'import_state.tail_hash', 'reports.sent_recipients' ], 'both upgrades are requested');
};

# Strategy: no lock for memory databases; errors when the lock cannot be made
subtest '_lock_file' => sub {
	is(reporter()->_lock_file('send'), undef, ':memory: needs no lock');

	my $fake = bless { 'db' => "$dir/absent/db" }, $CLASS;
	my $enoent = do { local $! = ENOENT; "$!" };
	throws_ok { $fake->_lock_file('send') }
		qr/\ACannot open lock file \Q$dir\/absent\/db.send.lock: $enoent\E at /, 'an unusable path croaks';

	$fake->{'db'} = "$dir/locked";
	my $lock = $fake->_lock_file('import');
	ok($lock && -e "$dir/locked.import.lock", 'the lock file is made');
};

# Strategy: arguments and files that must be refused
subtest 'import_history refuses bad input' => sub {
	my $object = reporter();
	throws_ok { $object->import_history(undef) } qr/\Ahistory path is required at /, 'undef path';
	throws_ok { $object->import_history('') } qr/\Ahistory path is required at /, 'empty path';

	my $enoent = do { local $! = ENOENT; "$!" };
	throws_ok { $object->import_history("$dir/none") } qr/\ACannot open \Q$dir\/none: $enoent\E at /, 'missing file';

	my $eisdir = do { local $! = EISDIR; "$!" };
	throws_ok { $object->import_history($dir) } qr/\ACannot open \Q$dir: $eisdir\E at /, 'a directory';
	is(scalar_of($object, 'SELECT COUNT(*) FROM import_state'), 0, 'no state is saved for it');
};

# Strategy: fail part way through, and expect nothing to be kept
subtest 'import_history is atomic' => sub {
	my $object = reporter();
	my $path = write_file("job a\naction 2\njob b\naction 2\n");

	my $calls = 0;
	my $insert = mock_scoped("${CLASS}::_insert_record" => sub {
		die "disk full\n" if(++$calls == 2);
		$_[0]->{'_dbh'}->do(q{INSERT INTO messages (job, reporter, received, ip, header_from, imported_at)
			VALUES ('a', '', 1, '', '', 1)});
		return 1;
	});
	throws_ok { $object->import_history($path) } qr/\Adisk full\n\z/, 'the error is passed on';
	is(scalar_of($object, 'SELECT COUNT(*) FROM messages'), 0, 'the first insert is rolled back');
	is(scalar_of($object, 'SELECT COUNT(*) FROM import_state'), 0, 'the offset is not saved');
	ok($object->{'_dbh'}{'AutoCommit'}, 'no transaction is left open');
	undef $insert;

	my $hash = mock_scoped("${CLASS}::_history_tail_hash" => sub { return undef });
	throws_ok { $object->import_history($path) } qr/\ACannot read \Q$path\E: /, 'an unreadable tail croaks';
};

# Strategy: see exactly which records reach _insert_record
subtest 'import_history parsing' => sub {
	my @seen;
	my $insert = mock_scoped("${CLASS}::_insert_record" => sub { push @seen, $_[1]; return 1 });

	my $hostile = "stray 1\nrua mailto:x\@orphan.example\n"
		. "job a\r\n\n indented 1\nevil_key 1\ndkim\nrua -\nrua\nreceived 1\naction 2\n"
		. "job b\ndkim d.example s 0 extra\nrua mailto:a\@b.example\narc_policy\naction\n";
	my $object = reporter();
	my $path = write_file($hostile);
	my $count = $object->import_history($path);
	returns_ok($count, { 'type' => 'integer', 'min' => 0 }, 'returns a count');
	is($count, 2, 'two records');
	dump_state('records', \@seen);
	is_deeply($seen[0], { 'job' => 'a', 'received' => '1', 'action' => '2' }, 'junk and unknown keys are ignored');
	is_deeply($seen[1]{'dkim'}, [ { 'domain' => 'd.example', 'selector' => 's', 'result' => '0' } ], 'extra dkim fields are ignored');
	is($seen[1]{'arc_policy'}, '', 'a bare arc_policy is empty');

	@seen = ();
	is($object->import_history(write_file("job c\nfrom a.example\n")), 0, 'a record with no action waits');
	is($object->import_history(write_file("job c\naction 2")), 0, 'a line with no newline waits');
	is($object->import_history(write_file('')), 0, 'an empty file is fine');
	is($object->import_history(write_file("\0\xff\n" . ('A' x 100_000) . "\n")), 0, 'binary and long lines are harmless');
	is(scalar(@seen), 0, 'nothing was inserted');
};

# Strategy: a caller's globals must neither affect the parser nor be changed
subtest 'import_history and caller globals' => sub {
	my $insert = mock_scoped("${CLASS}::_insert_record" => sub { return 1 });
	my $path = write_file("job a\naction 2\njob b\naction 2\n");

	local $_ = 'keep';
	local $@ = '';
	{
		local $/;
		is(reporter()->import_history($path), 2, 'slurp mode in the caller is overridden');
		ok(!defined($/), 'and restored');
	}
	{
		local $/ = 'job';
		is(reporter()->import_history($path), 2, 'an odd record separator is overridden');
		is($/, 'job', 'and restored');
	}
	is($_, 'keep', '$_ is untouched');
};

# Strategy: each required field broken in turn, then hostile optional fields
subtest '_insert_record' => sub {
	my $object = reporter();
	my %bad = (
		'job' => [ undef, '', '   ' ],
		'from' => [ undef, '', 'not a domain', "a.example'; DROP TABLE messages" ],
		'ipaddr' => [ undef, '', '999.1.1.1', 'localhost' ],
		'received' => [ undef, '', 'soon', '1.5', '1e9' ],
	);
	foreach my $key (sort keys %bad) {
		foreach my $value (@{$bad{$key}}) {
			is($object->_insert_record(record($key => $value)), 0, "bad $key is refused: " . ($value // 'undef'));
		}
	}
	is(scalar_of($object, 'SELECT COUNT(*) FROM messages'), 0, 'nothing is stored');

	my $result = $object->_insert_record(record(
		'job' => "x'); DELETE FROM messages; --", 'p' => 'junk',
		'dkim' => [ { 'domain' => 'bad domain' }, { 'domain' => 'D.Example.', 'selector' => '-', 'result' => 'x' } ],
	));
	returns_ok($result, { 'type' => 'integer', 'min' => 1, 'max' => 1 }, 'success returns 1');
	is(scalar_of($object, 'SELECT job FROM messages'), "x'); DELETE FROM messages; --", 'SQL text is stored as data');
	is(scalar_of($object, 'SELECT p FROM messages'), undef, 'a non-number is stored as NULL');
	is(scalar_of($object, 'SELECT COUNT(*) FROM signatures'), 1, 'the bad signature is dropped');
	is(scalar_of($object, 'SELECT domain FROM signatures'), 'd.example', 'the domain is normalised');
	is(scalar_of($object, 'SELECT selector FROM signatures'), '', 'a dash selector is empty');

	my $valid = mock_scoped("${CLASS}::_valid_ip" => sub { return 0 });
	is($object->_insert_record(record()), 0, 'the address check is obeyed');
};

# Strategy: only unfinished reports, oldest first
subtest 'pending_reports' => sub {
	my $object = reporter();
	is_deeply([ $object->pending_reports() ], [], 'an empty database');
	my $id = 0;
	foreach my $status (qw(failed sent skipped pending)) {
		$object->_store_report(report('report_id' => 'r' . ++$id), [], $status, undef);
	}
	my @rows = $object->pending_reports();
	is_deeply([ map { $_->{'status'} } @rows ], [ 'failed', 'pending' ], 'sent and skipped are left out');
	returns_ok(\@rows, { 'type' => 'arrayref' }, 'a list of rows');

	$object->{'_dbh'}->disconnect();
	throws_ok { $object->pending_reports() } qr/inactive|disconnect/i, 'a lost database is an error';
};

# Strategy: every guard clause, and no side effect before they pass
subtest 'send_reports guards' => sub {
	my $object = reporter();
	my $locked = 0;
	my $lock = mock_scoped("${CLASS}::_lock_file" => sub { $locked++ });
	my %good = ('date' => $config{'day'}, 'org_name' => $config{'org'}, 'email' => $config{'email'});

	foreach my $case (
		[ { 'org_name' => undef }, qr/\Aorg_name is required at / ],
		[ { 'org_name' => "a\nBcc: x\@y.z" }, qr/\Aorg_name contains a control character at / ],
		[ { 'email' => '' }, qr/\Aemail is required at / ],
		[ { 'email' => 'nobody' }, qr/\Aemail is not a valid address: nobody at / ],
		[ { 'from' => '' }, qr/\Afrom is required at / ],
		[ { 'from' => '-oQ@x.example' }, qr/\Afrom is not a valid address: -oQ\@x\.example at / ],
		[ { 'sendmail' => '' }, qr/\Asendmail is required at / ],
		[ { 'sendmail' => "/bin/true\0" }, qr/\Asendmail contains a control character at / ],
		[ { 'date' => '2026-02-30' }, qr/\AInvalid date: 2026-02-30 at / ],
		[ { 'date' => '' }, qr/\Adate must be YYYY-MM-DD:  at / ],
	) {
		throws_ok { $object->send_reports(%good, %{$case->[0]}) } $case->[1], 'refused: ' . join(' ', map { $_ // 'undef' } %{$case->[0]});
	}
	is($locked, 0, 'no lock is taken for bad arguments');
};

# Strategy: replace every step, and follow each branch of the main loop
subtest 'send_reports branches' => sub {
	my @stored;
	my %answer = ('wanted' => [ target($config{'address'}) ], 'dns' => undef, 'fit' => 1, 'deliver' => 1);
	my @mocks = (
		mock_scoped("${CLASS}::_yesterday_utc" => sub { return $config{'day'} }),
		mock_scoped("${CLASS}::_domains_with_unreported" => sub { return ($config{'domain'}) }),
		mock_scoped("${CLASS}::_messages_for_domain" => sub {
			return ({ 'id' => 1, 'received' => 2, 'rua' => 'new' }, { 'id' => 2, 'received' => 1, 'rua' => 'old' });
		}),
		mock_scoped("${CLASS}::_rua_recipients" => sub {
			$answer{'rua'} = $_[0];
			return @{$answer{'wanted'}};
		}),
		mock_scoped("${CLASS}::_authorized_recipients" => sub {
			return (undef, $answer{'dns'}) if($answer{'dns'});
			return ($answer{'allowed'} || $_[2], undef);
		}),
		mock_scoped("${CLASS}::_build_report" => sub { return report('message_count' => 2) }),
		mock_scoped("${CLASS}::_fit_rua_recipients" => sub { return $answer{'fit'} ? @{$_[1]} : () }),
		mock_scoped("${CLASS}::_store_report" => sub { push @stored, $_[3]; return 1 }),
		mock_scoped("${CLASS}::_deliver_report" => sub { return $answer{'deliver'} ? (1) : (0, 'boom') }),
		mock_scoped("${CLASS}::pending_reports" => sub { return () }),
	);
	my $run = sub {
		my %args = @_;
		@stored = ();
		return reporter()->send_reports('org_name' => $config{'org'}, 'email' => $config{'email'}, %args);
	};

	my $result = $run->();
	returns_ok($result, { 'type' => 'hashref' }, 'returns a hash');
	memory_cycle_ok($result, 'the result has no cycle');
	is($result->{'sent'}[0]{'message_count'}, 2, 'sent');
	is($answer{'rua'}, 'new', 'the newest rua is used');
	is_deeply(\@stored, ['pending'], 'stored before delivery');

	$answer{'deliver'} = 0;
	is($run->()->{'failed'}[0]{'error'}, 'boom', 'a delivery failure is reported');

	$result = $run->('dry_run' => 1);
	is(scalar(@{$result->{'previews'}}), 1, 'a dry run previews');
	is_deeply(\@stored, [], 'and stores nothing');

	$answer{'fit'} = 0;
	is($run->()->{'skipped'}[0]{'reason'}, 'report size exceeds all rua size limits', 'too big');
	is_deeply(\@stored, ['skipped'], 'recorded as skipped');

	$answer{'dns'} = 'DNS broke';
	is($run->()->{'failed'}[0]{'error'}, "DNS broke; run again with date $config{'day'}", 'DNS failure');
	is_deeply(\@stored, [], 'nothing is recorded');

	@answer{'dns', 'allowed'} = (undef, []);
	is($run->()->{'skipped'}[0]{'reason'}, 'external rua address not authorized', 'unauthorised');
	$answer{'wanted'} = [];
	is($run->()->{'skipped'}[0]{'reason'}, 'no mailto rua in DMARC record', 'no address');
	$run->('dry_run' => 1);
	is_deeply(\@stored, [], 'a dry run records no skip');
};

# Strategy: queued reports are retried, whether they then succeed or not
subtest 'send_reports retries' => sub {
	my @mocks = (
		mock_scoped("${CLASS}::pending_reports" => sub { return (report('report_id' => 'ok'), report('report_id' => 'bad')) }),
		mock_scoped("${CLASS}::_deliver_report" => sub { return $_[1]{'report_id'} eq 'ok' ? (1) : (0, 'still broken') }),
		mock_scoped("${CLASS}::_domains_with_unreported" => sub { return ($config{'domain'}) }),
		mock_scoped("${CLASS}::_messages_for_domain" => sub { return () }),
	);
	my $result = reporter()->send_reports('org_name' => $config{'org'}, 'email' => $config{'email'});
	is($result->{'sent'}[0]{'retried'}, 1, 'success is marked as a retry');
	is($result->{'failed'}[0]{'error'}, 'still broken', 'failure is kept');
	is_deeply($result->{'skipped'}, [], 'a domain with no messages is passed over');
};

# Strategy: day boundaries, reported messages and hostile domain text
subtest '_domains_with_unreported and _messages_for_domain' => sub {
	my $object = reporter();
	my %message = ('before' => -1, 'first' => 0, 'last' => 86399, 'after' => 86400);
	foreach my $job (sort keys %message) {
		$object->_insert_record(record('job' => $job, 'from' => "$job.example", 'received' => $config{'begin'} + $message{$job}));
	}
	$object->_insert_record(record('job' => 'sub', 'from' => 'a.first.example', 'pdomain' => 'first.example'));
	my @day = @config{'begin', 'end'};

	is_deeply([ $object->_domains_with_unreported(@day) ], [ 'first.example', 'last.example' ], 'the day is half open');
	my @rows = $object->_messages_for_domain('first.example', @day);
	is_deeply([ map { $_->{'job'} } @rows ], [ 'first', 'sub' ], 'subdomains join their policy domain');
	returns_ok(\@rows, { 'type' => 'arrayref' }, 'a list of rows');
	is_deeply([ $object->_messages_for_domain(q{' OR '1'='1}, @day) ], [], 'no SQL injection');

	$object->_store_report(report(), [ map { $_->{'id'} } @rows ], 'sent', undef);
	is_deeply([ $object->_domains_with_unreported(@day) ], ['last.example'], 'reported messages are excluded');
	is_deeply([ $object->_messages_for_domain('first.example', @day) ], [], 'from both queries');
};

# Strategy: order must not depend on insertion order
subtest '_signatures_for' => sub {
	my $object = reporter();
	$object->_insert_record(record('dkim' => [ { 'domain' => 'z.example' }, { 'domain' => 'a.example' } ]));
	my @rows = $object->_signatures_for(1);
	is_deeply([ map { $_->{'domain'} } @rows ], [ 'a.example', 'z.example' ], 'sorted');
	is_deeply([ $object->_signatures_for(undef) ], [], 'no id, no rows');
	is_deeply([ $object->_signatures_for('1 OR 1=1') ], [], 'no SQL injection');
};

# Strategy: collaborators are stubbed; then compression fails
subtest '_build_report' => sub {
	my @mocks = (
		mock_scoped("${CLASS}::_new_report_id" => sub { return 'ID' }),
		mock_scoped("${CLASS}::_build_xml" => sub { return "<x>\x{2603}</x>" }),
	);
	my $object = reporter();
	my @args = ($config{'domain'}, 1, 2, $config{'org'}, $config{'email'}, $config{'from'}, {}, [ 1, 2 ]);
	my $result = $object->_build_report(@args);
	returns_ok($result, { 'type' => 'hashref' }, 'returns a hash');
	memory_cycle_ok($result, 'no cycle');
	is($result->{'filename'}, "receiver.example!$config{'domain'}!1!2.xml.gz", 'RFC 7489 name');
	is($result->{'message_count'}, 2, 'count');
	like($result->{'content'}, qr/\A[A-Za-z0-9+\/]+=*\z/, 'base64 with wide characters in the XML');

	@args[4, 5] = ('bad', 'bad');
	like($object->_build_report(@args)->{'filename'}, qr/\Alocalhost!/, 'no domain falls back to localhost');

	push @mocks, mock_scoped("${CLASS}::gzip" => sub { $Mail::DMARC::Reporter::GzipError = 'broken'; return 0 });
	throws_ok { $object->_build_report(@args) } qr/\ACannot compress report: broken at /, 'compression failure croaks';
};

# Strategy: every value in the XML may come from a hostile sender
subtest '_build_xml' => sub {
	my $group = mock_scoped("${CLASS}::_group_messages" => sub {
		return ({
			'source_ip' => '<ip>', 'count' => 1, 'disposition' => 'none', 'dkim' => 'fail', 'spf' => 'fail',
			'header_from' => 'h.example', 'envelope_from' => '', 'spf_result' => 'none',
			'signatures' => [ { 'domain' => '"d"', 'selector' => '', 'result' => 'fail' } ],
		});
	});
	my $xml = reporter()->_build_xml('<d>', 1, 2, ']]><a>&', 'e', 'i', { 'pct' => 101 }, []);
	returns_ok($xml, { 'type' => 'string' }, 'returns a string');
	like($xml, qr{<org_name>\]\]&gt;&lt;a&gt;&amp;</org_name>}, 'org_name is escaped');
	like($xml, qr{<source_ip>&lt;ip&gt;</source_ip>}, 'record fields are escaped');
	like($xml, qr{<domain>&quot;d&quot;</domain>}, 'signature fields are escaped');
	like($xml, qr{<pct>100</pct>}, 'pct over 100 is replaced');
	unlike($xml, qr/<selector>/, 'an empty selector is left out');
	like($xml, qr{<spf>\s*<domain>h\.example</domain>}, 'SPF falls back to header_from');
	foreach my $pct (undef, -1, 'x', "50\n") {
		like(reporter()->_build_xml('d', 1, 2, 'o', 'e', 'i', { 'pct' => $pct }, []), qr{<pct>100</pct>}, 'bad pct');
	}
};

# Strategy: identical messages merge, and nothing else does
subtest '_group_messages' => sub {
	my @signatures = ({ 'domain' => 'a', 'selector' => 's', 'result' => 7 }, { 'domain' => 'b', 'selector' => undef, 'result' => 0 });
	my @mocks = (
		mock_scoped("${CLASS}::_signatures_for" => sub { return @signatures }),
		mock_scoped("${CLASS}::_normalize_ip" => sub { return $_[0] }),
	);
	my $object = reporter();
	my %base = ('id' => 1, 'ip' => 'b', 'action' => 2);
	my @groups = $object->_group_messages([ {%base}, {%base}, { %base, 'ip' => 'a' } ]);
	dump_state('groups', \@groups);
	is_deeply([ map { "$_->{'source_ip'}$_->{'count'}" } @groups ], [ 'a1', 'b2' ], 'grouped and sorted');
	is_deeply([ map { $_->{'domain'} } @{$groups[0]{'signatures'}} ], [ 'a', 'b' ], 'signatures keep the order of _signatures_for');
	memory_cycle_ok(\@groups, 'no cycle');
	is_deeply([ $object->_group_messages([]) ], [], 'no messages, no groups');

	# A field must not be able to imitate the boundary between two fields
	@groups = $object->_group_messages([ { %base, 'header_from' => "x\x1f", 'envelope_from' => 'y' },
		{ %base, 'header_from' => 'x', 'envelope_from' => 'y' } ]);
	is(scalar(@groups), 2, 'different header_from values stay apart');
};

# Strategy: rollback on any failure, leaving no transaction open
subtest '_store_report' => sub {
	my $object = reporter();
	$object->_insert_record(record());
	my $id = $object->_store_report(report('id' => undef), [1], 'pending', undef);
	returns_ok($id, { 'type' => 'integer', 'min' => 1 }, 'returns the row id');

	throws_ok { $object->_store_report(report(), [], 'pending', undef) } qr/UNIQUE/, 'a duplicate report id';
	throws_ok { $object->_store_report(report('report_id' => 'r2'), [999], 'pending', undef) }
		qr/FOREIGN KEY/, 'an unknown message';
	throws_ok { $object->_store_report(report('report_id' => 'r3'), [ 1, 1 ], 'pending', undef) }
		qr/UNIQUE/, 'a repeated message';
	is(scalar_of($object, 'SELECT COUNT(*) FROM reports'), 1, 'failures leave no rows');
	ok($object->{'_dbh'}{'AutoCommit'}, 'no transaction is left open');
};

# Strategy: tampered database rows must never reach sendmail
subtest '_deliver_report guards' => sub {
	my $built = 0;
	my $build = mock_scoped("${CLASS}::_build_message" => sub { $built++; return '' });
	my $object = reporter();
	foreach my $case (
		[ { 'id' => undef }, 'Report has no ID' ],
		[ { 'content' => '' }, 'Report has no content' ],
		[ { 'recipients' => undef }, 'Report has no recipients' ],
		[ { 'recipients' => 'a@b.example, -x@b.example' }, 'Invalid recipient: -x@b.example' ],
		[ { 'from_addr' => '-bs' }, 'Report has an invalid header value' ],
		[ { 'filename' => "a\r\nBcc: z" }, 'Report has an invalid header value' ],
		[ { 'domain' => undef }, 'Report has an invalid header value' ],
		[ { 'report_id' => '' }, 'Report has an invalid header value' ],
	) {
		is_deeply([ $object->_deliver_report(report(%{$case->[0]}), '/bin/false') ], [ 0, $case->[1] ], $case->[1]);
	}
	is($built, 0, 'no message was built');
};

# Strategy: sendmail missing, failing, or not reading; caller globals set
subtest '_deliver_report delivery' => sub {
	my @errors;
	my @mocks = (
		mock_scoped("${CLASS}::_build_message" => sub { return "body\n" }),
		mock_scoped("${CLASS}::_delivery_failed" => sub { push @errors, $_[2]; return (0, $_[2]) }),
	);
	my $object = reporter();
	my $script = sub {
		return fake_sendmail("$dir/sendmail" . ++$files, $_[0]);
	};

	{
		local $SIG{'__WARN__'} = sub { };
		$object->_deliver_report(report(), "$dir/no-sendmail");
	}
	# Windows may hand an unknown program to cmd.exe, which then fails
	my $missing = $^O eq 'MSWin32'
		? qr/\A(?:Cannot run |sendmail failed with status )/
		: qr/\ACannot run \Q$dir\E\/no-sendmail: /;
	like($errors[-1], $missing, 'a missing program');
	$object->_deliver_report(report(), $script->('my @mail = <STDIN>; exit 75;'));
	is($errors[-1], 'sendmail failed with status 75', 'a failing program');

	my $out = "$dir/delivered";
	my $keep = $script->("open(my \$fh, '>', '$out') or die; print {\$fh} <STDIN>;");
	my @status;
	{
		local $\ = 'TRAILER';
		local $, = ':';
		@status = $object->_deliver_report(report('id' => 5), $keep);
	}
	is($status[0], 1, 'success');
	open(my $fh, '<', $out) or die "Cannot read $out: $!";
	is(do { local $/; <$fh> }, "body\n", 'output separators of the caller are not sent');

	my $count = @errors;
	is_deeply(
		[ $object->_deliver_report(report('sent_recipients' => $config{'address'}), "$dir/no-sendmail") ],
		[ 1, undef ], 'nobody left to send to',
	);
	is(scalar(@errors), $count, 'sendmail is not run again');
};

# Strategy: header values are fixed by the caller; the boundary is collaborator free
subtest '_build_message' => sub {
	my $date = mock_scoped("${CLASS}::_rfc5322_date" => sub { return 'DATE' });
	my $message = Mail::DMARC::Reporter::_build_message(report(), [ 'a@b.example', 'c@d.example' ]);
	returns_ok($message, { 'type' => 'string' }, 'returns a string');
	like($message, qr/^To: a\@b\.example, c\@d\.example\nSubject: /m, 'recipients');
	like($message, qr/^Date: DATE$/m, 'date');
	like($message, qr/\n--=_dmarc_\S+--\n\z/, 'closed MIME boundary');
	$message = Mail::DMARC::Reporter::_build_message(report('from_addr' => 'x', 'email' => undef), []);
	like($message, qr/Submitter: localhost Report-ID: <r1\@localhost>/, 'no domain falls back to localhost');
};

# Strategy: the row is marked, and a lost database is not hidden
subtest '_delivery_failed' => sub {
	my $object = reporter();
	$object->_store_report(report(), [], 'pending', undef);
	is_deeply([ $object->_delivery_failed({ 'id' => 1 }, q{'; --}) ], [ 0, q{'; --} ], 'returns the error');
	is(scalar_of($object, 'SELECT error FROM reports'), q{'; --}, 'stored as data');
	is(scalar_of($object, 'SELECT status FROM reports'), 'failed', 'marked failed');
	$object->{'_dbh'}->disconnect();
	throws_ok { $object->_delivery_failed({ 'id' => 1 }, 'x') } qr/inactive|disconnect/i, 'database error';
};

# Strategy: malformed and impossible dates croak; real ones work in any year
subtest '_day_bounds and _yesterday_utc' => sub {
	foreach my $date ('2026-1-1', '20261228', "2026-12-28\n", ' 2026-12-28', 'today', '2026-12-28; rm') {
		throws_ok { Mail::DMARC::Reporter::_day_bounds($date) } qr/\Adate must be YYYY-MM-DD: \Q$date\E/, 'malformed';
	}
	foreach my $date (qw(2026-00-01 2026-13-01 2026-01-00 2026-04-31 2027-02-29 9999-99-99)) {
		throws_ok { Mail::DMARC::Reporter::_day_bounds($date) } qr/\AInvalid date: \Q$date\E at /, "impossible $date";
	}
	is_deeply([ Mail::DMARC::Reporter::_day_bounds($config{'day'}) ], [ @config{'begin', 'end'} ], 'bounds');
	my @epoch;
	lives_ok { @epoch = Mail::DMARC::Reporter::_day_bounds('1970-01-01') } 'an old date is accepted';
	is_deeply(\@epoch, [ 0, 86400 ], 'the epoch day');

	my $failing = mock_scoped("${CLASS}::timegm" => sub { die "range\n" });
	throws_ok { Mail::DMARC::Reporter::_day_bounds($config{'day'}) } qr/\AInvalid date: $config{'day'}/, 'timegm failure';
	undef $failing;

	like(Mail::DMARC::Reporter::_yesterday_utc(), qr/\A\d{4}-\d\d-\d\d\z/, 'yesterday is a date');
};

# Strategy: the ID is safe in a file name and header, whatever the domain
subtest '_new_report_id' => sub {
	my $hash = mock_scoped("${CLASS}::md5_hex" => sub { return 'f' x 32 });
	my $id = Mail::DMARC::Reporter::_new_report_id("a\n<>", 1, 2);
	returns_ok($id, { 'type' => 'string' }, 'returns a string');
	is($id, '1-2-' . ('f' x 16), 'only the times and a digest appear');
};

# Strategy: anyone can publish any rua text
subtest '_rua_recipients' => sub {
	my @hostile = (
		undef, '', ',,,', 'a@b.example', 'http://x.example', 'mailto:', 'mailto:@b.example',
		'mailto:a@', 'mailto:-oX@b.example', 'mailto:a b@c.example', 'mailto:<a@b.example>',
		'mailto:a@b.example!10x', 'mailto:a@b.example!!', "mailto:a\0\@b.example", 'mailto:a@b@c.example',
	);
	foreach my $rua (@hostile) {
		is_deeply([ Mail::DMARC::Reporter::_rua_recipients($rua) ], [], 'refused: ' . ($rua // 'undef'));
	}
	my @got = Mail::DMARC::Reporter::_rua_recipients(
		"MAILTO:a\@b.example!2K?subject=x, mailto:a\@b.example\nmailto:c\@d.example!0"
	);
	is_deeply(\@got, [ target('a@b.example', 2048), target('c@d.example', 0) ], 'sizes, queries and duplicates');
	returns_ok(\@got, { 'type' => 'arrayref' }, 'a list');
	my $many = join(',', map { "mailto:u$_\@b.example" } 1 .. 2000);
	is(scalar(() = Mail::DMARC::Reporter::_rua_recipients($many)), 2000, 'a long list is handled');
};

# Strategy: look-alike domains, partial DNS failure and hostile overrides
subtest '_authorized_recipients' => sub {
	my @asked;
	my @reply = ([], undef);
	my @mocks = (
		mock_scoped("${CLASS}::_report_records" => sub { push @asked, $_[2]; return @reply }),
		mock_scoped("${CLASS}::_apply_override" => sub { return (target('o@x.example'), target('o@x.example')) }),
	);
	my $object = reporter();
	my $domain = $config{'domain'};
	my @mine = (target("a\@$domain"), target("b\@Sub.$domain"));
	my ($allowed) = $object->_authorized_recipients($domain, \@mine);
	is(scalar(@$allowed), 2, 'own addresses');
	is(scalar(@asked), 0, 'need no lookup');

	@asked = ();
	$object->_authorized_recipients($domain, [ map { target("a\@$_") } "bad$domain", "$domain.evil.example", 'exampleXorg' ]);
	is(scalar(@asked), 3, 'look-alikes are checked');

	($allowed) = $object->_authorized_recipients($domain, [ target('a@x.example') ]);
	is(scalar(@$allowed), 1, 'override results are not repeated');
	memory_cycle_ok($allowed, 'no cycle');

	@reply = (undef, 'down');
	is_deeply([ $object->_authorized_recipients($domain, [ @mine, target('a@x.example') ]) ], [ undef, 'down' ], 'one failure fails all');
};

# Strategy: forged, malformed and missing DNS answers
subtest '_report_records' => sub {
	my $ask = sub {
		my ($answer, $host) = @_;
		my $resolver = Fake::Resolver->new($answer);
		my @got = reporter('resolver' => $resolver)->_report_records($config{'domain'}, $host // $config{'external'});
		return (@got, $resolver->{'asked'});
	};
	my $name = "$config{'domain'}._report._dmarc.$config{'external'}";

	foreach my $rcode (qw(SERVFAIL REFUSED FORMERR)) {
		my ($records, $error) = $ask->($rcode);
		is($error, "DNS lookup of $name failed: $rcode", $rcode);
		is($records, undef, 'no records');
	}
	is(($ask->(undef))[1], "DNS lookup of $name failed: query timed out", 'no reply');
	is_deeply(($ask->('NXDOMAIN'))[0], [], 'no such name');
	is_deeply(($ask->([ 'v=DMARC10', ' v=DMARC1', 'xv=DMARC1', 'v=dmarc2' ]))[0], [], 'near misses');
	is_deeply(($ask->([ 'v = DMARC1 ; x' ]))[0], [ 'v = DMARC1 ; x' ], 'spaced tags');

	foreach my $host ('a..example', '-a.example', ('a' x 300) . '.example') {
		my ($records, $error, $asked) = $ask->([ 'v=DMARC1' ], $host);
		is_deeply([ $records, scalar(@$asked) ], [ [], 0 ], 'an impossible name is not looked up');
	}

	my $dies = bless {}, 'Fake::Dies';
	{ no warnings 'once'; *Fake::Dies::send = sub { die "socket\n" }; }
	is_deeply([ reporter('resolver' => $dies)->_report_records('a.example', 'b.example') ],
		[ undef, 'DNS lookup of a.example._report._dmarc.b.example failed: socket' ],
		'a resolver that dies is reported as a failed lookup');
};

# Strategy: an override must never move reports to another host
subtest '_apply_override' => sub {
	my $original = target('a@x.example', 10);
	my $apply = sub { return [ Mail::DMARC::Reporter::_apply_override($original, 'x.example', [@_]) ] };
	is_deeply($apply->(), [], 'no record, no target');
	is_deeply($apply->('v=DMARC1'), [$original], 'no override');
	is_deeply($apply->('v=DMARC1; rua=mailto:b@evil.example'), [], 'another host');
	is_deeply($apply->('v=DMARC1; rua=mailto:b@sub.x.example'), [], 'a subdomain is another host');
	is_deeply($apply->('v=DMARC1; rua=junk'), [], 'an unusable override sends nothing');
	is_deeply($apply->('v=DMARC1; RUA = mailto:b@X.Example'), [ target('b@X.Example', 10) ], 'same host keeps the limit');
	is_deeply($apply->('v=DMARC1; rua=mailto:b@x.example!1k'), [ target('b@x.example', 1024) ], 'new limit');
	is_deeply($original, target('a@x.example', 10), 'the input is not changed');
};

# Strategy: limits at, just under and absent
subtest '_fit_rua_recipients' => sub {
	my $build = mock_scoped("${CLASS}::_build_message" => sub { return 'x' x 100 });
	my @targets = (target('a', 100), target('b', 99), target('c', undef), target('d', 0));
	is_deeply([ map { $_->{'address'} } Mail::DMARC::Reporter::_fit_rua_recipients({}, \@targets) ], [ 'a', 'c' ], 'limits');
	is_deeply([ Mail::DMARC::Reporter::_fit_rua_recipients({}, []) ], [], 'no targets');
};

# Strategy: injection into headers and the sendmail command line
subtest 'address helpers' => sub {
	my @bad = (undef, '', 'a', '@b', 'a@', 'a@b.', 'a@-b', 'a@b c', "a\n\@b", 'a@b,c@d', 'a"@b', '-a@b', 'a\\@b', 'a@b/c');
	foreach my $address (@bad) {
		is(Mail::DMARC::Reporter::_valid_address($address), 0, 'invalid: ' . ($address // 'undef'));
	}
	is(Mail::DMARC::Reporter::_valid_address($config{'address'}), 1, 'valid');
	foreach my $address (undef, '', 'a', '@b', 'a@') {
		is(Mail::DMARC::Reporter::_address_domain($address), undef, 'no domain');
	}
	is(Mail::DMARC::Reporter::_address_domain('a@B.Example'), 'b.example', 'lower case');

	throws_ok { Mail::DMARC::Reporter::_check_header_text('x', undef) } qr/\Ax is required at /, 'undef';
	foreach my $value ("a\rb", "a\nb", "a\0b", "a\x7f", "a\tb") {
		throws_ok { Mail::DMARC::Reporter::_check_header_text('x', $value) } qr/\Ax contains a control character at /, 'control';
	}
	lives_ok { Mail::DMARC::Reporter::_check_header_text('x', '0') } 'zero is a value';
};

# Strategy: unknown, missing and absurd codes must give a safe value
subtest 'code mapping helpers' => sub {
	my @warnings;
	local $SIG{'__WARN__'} = sub { push @warnings, @_ };
	my @junk = (undef, '', 'x', -1, $config{'huge'}, 0 + $config{'huge'}, "1\n2", 1.5);

	foreach my $value (@junk) {
		my $shown = $value // 'undef';
		like(Mail::DMARC::Reporter::_policy_name($value, 'reject'), qr/\A(?:reject|none|quarantine)\z/, "policy $shown");
		like(Mail::DMARC::Reporter::_policy_name($value, 'reject'), qr/\A(?:reject|none|quarantine)\z/, "sp $shown");
		is(Mail::DMARC::Reporter::_alignment_name($value), 'r', "alignment $shown");
	}
	foreach my $value (undef, $config{'huge'}) {
		is(Mail::DMARC::Reporter::_disposition($value), 'none', 'disposition');
		is(Mail::DMARC::Reporter::_pass_fail($value), 'fail', 'alignment');
		is(Mail::DMARC::Reporter::_spf_result($value), 'none', 'SPF');
		is(Mail::DMARC::Reporter::_dkim_result($value), 'none', 'DKIM');
	}
	is_deeply(\@warnings, [], 'no warnings from junk') or dump_state('warnings', \@warnings);

	is_deeply([ map { Mail::DMARC::Reporter::_disposition($_) } 0, 1, 2, 4 ], [qw(reject reject none quarantine)], 'dispositions');
	is_deeply([ map { Mail::DMARC::Reporter::_policy_name($_) } 110, 113, 114, 'REJECT', undef ],
		[qw(none quarantine reject reject none)], 'policies');
	is(Mail::DMARC::Reporter::_policy_name(0, 'reject'), 'reject', 'sp 0 is unset');
	is(Mail::DMARC::Reporter::_alignment_name(115), 's', 'strict');
	is(Mail::DMARC::Reporter::_spf_result(2), 'softfail', 'SPF 2');
	is(Mail::DMARC::Reporter::_dkim_result(8), 'policy', 'DKIM 8');
};

# Strategy: numbers that chr() cannot take must not be fatal
subtest '_first_letter' => sub {
	foreach my $value (-1, 128, $config{'huge'}) {
		is(Mail::DMARC::Reporter::_first_letter($value), '', "not ASCII: $value");
	}
	is(Mail::DMARC::Reporter::_first_letter(115), 's', 'a code');
	is(Mail::DMARC::Reporter::_first_letter('Strict'), 's', 'a word');
	is(Mail::DMARC::Reporter::_first_letter(''), '', 'empty');
};

# Strategy: offsets past the end and unreadable handles
subtest '_history_tail_hash' => sub {
	my $text = join('', 'a' .. 'z') x 20;
	open(my $fh, '<', \$text) or die "Cannot open string: $!";
	is(Mail::DMARC::Reporter::_history_tail_hash($fh, 0), md5_hex(''), 'nothing read');
	is(Mail::DMARC::Reporter::_history_tail_hash($fh, 3), md5_hex('abc'), 'short');
	is(Mail::DMARC::Reporter::_history_tail_hash($fh, length($text)), md5_hex(substr($text, -$config{'tail'})), 'only the tail');
	is(Mail::DMARC::Reporter::_history_tail_hash($fh, length($text) + 10), undef, 'past the end');
	close($fh);
	local $SIG{'__WARN__'} = sub { };
	is(Mail::DMARC::Reporter::_history_tail_hash($fh, 3), undef, 'a closed handle');
};

# Strategy: names that resolve or look like addresses must not pass
subtest 'IP helpers' => sub {
	foreach my $ip (undef, '', 'localhost', '1.2.3', '1.2.3.256', '1.2.3.4 ', "1.2.3.4\n", '::g', 'fe80::1%eth0', ':::') {
		is(Mail::DMARC::Reporter::_valid_ip($ip), 0, 'invalid: ' . ($ip // 'undef'));
	}
	is(Mail::DMARC::Reporter::_valid_ip('::ffff:192.0.2.1'), 1, 'mapped');
	is(Mail::DMARC::Reporter::_normalize_ip(undef), '', 'undef');
	is(Mail::DMARC::Reporter::_normalize_ip('::1'), '0000:' x 7 . '0001', 'expanded');
	foreach my $ip ($config{'ip'}, 'fe80::1%eth0', 'junk:') {
		is(Mail::DMARC::Reporter::_normalize_ip($ip), $ip, 'left alone');
	}
	{
		# As on Windows, where the library accepts more than it should
		my $lenient = mock_scoped("${CLASS}::inet_pton" => sub { return 'packed' });
		foreach my $ip ('1', '1.2.3', '01.2.3.4', '::ffff:1.2.3') {
			is(Mail::DMARC::Reporter::_valid_ip($ip), 0, "short or odd form refused: $ip");
		}
		is(Mail::DMARC::Reporter::_valid_ip('255.249.199.0'), 1, 'four numbers accepted');
	}
	my $broken = mock_scoped("${CLASS}::inet_pton" => sub { die "unsupported\n" });
	is(Mail::DMARC::Reporter::_valid_ip('::1'), 0, 'a failing inet_pton is not fatal');
	is(Mail::DMARC::Reporter::_normalize_ip('::1'), '::1', 'for either helper');
};

# Strategy: markup, control characters and oversize labels
subtest 'text helpers' => sub {
	is(Mail::DMARC::Reporter::_xml_escape(q{<a b="'">&amp;}), '&lt;a b=&quot;&apos;&quot;&gt;&amp;amp;', 'escaped once');
	is(Mail::DMARC::Reporter::_xml_escape("a\0\x0b\x1fb"), 'ab', 'illegal XML characters are removed');
	is(Mail::DMARC::Reporter::_xml_escape(undef), '', 'undef');
	my $escape = mock_scoped("${CLASS}::_xml_escape" => sub { return 'E' });
	is(Mail::DMARC::Reporter::_element(2, 'n', '<'), "    <n>E</n>\n", '_element escapes and indents');
	undef $escape;

	foreach my $domain (undef, '', '.', 'a..b', '-a.b', 'a-.b', 'a b', 'a_b.c', '<a>', ('a' x 64) . '.b', join('.', ('a') x 200)) {
		is(Mail::DMARC::Reporter::_clean_domain($domain), undef, 'invalid domain');
	}
	is(Mail::DMARC::Reporter::_clean_domain(" A.Example.\n"), 'a.example', 'normalised');
	is(Mail::DMARC::Reporter::_clean_text(" a\0\nb "), 'a  b', 'controls become spaces');
	is(Mail::DMARC::Reporter::_clean_text(undef), undef, 'undef text');
	foreach my $value (undef, '', ' ', '+1', '0x10', '1 2', '--1', 'NaN', 'Inf', $config{'huge'}) {
		is(Mail::DMARC::Reporter::_int_value($value), undef, 'not a usable integer: ' . ($value // 'undef'));
	}
	is(Mail::DMARC::Reporter::_int_value(" -12\n"), -12, 'integer');
	like(Mail::DMARC::Reporter::_rfc5322_date(0), qr/\AThu, 01 Jan 1970 00:00:00 \+0000\z/, 'date header');
};

# Strategy: helpers must not change the caller's $_ or strings passed in
subtest 'helpers leave caller data alone' => sub {
	local $_ = 'keep';
	my $value = " A.Example.\n";
	Mail::DMARC::Reporter::_clean_domain($value);
	Mail::DMARC::Reporter::_clean_text($value);
	Mail::DMARC::Reporter::_int_value($value);
	Mail::DMARC::Reporter::_xml_escape($value);
	Mail::DMARC::Reporter::_rua_recipients('mailto:a@b.example');
	Mail::DMARC::Reporter::_valid_ip('::1');
	is($value, " A.Example.\n", 'arguments are copied');
	is($_, 'keep', '$_ is untouched');
};

restore_all();
# Strategy: speed that is easy to lose by changing a query or a loop
subtest 'no work that grows with history or repeats itself' => sub {
	my $object = reporter();
	my $dbh = $object->{'_dbh'};
	my $plan = sub { return join(' ', map { $_->[3] } @{ $dbh->selectall_arrayref("EXPLAIN QUERY PLAN $_[0]") }) };
	my $policy = q{COALESCE(NULLIF(policy_domain, ''), header_from)};
	like($plan->('SELECT * FROM messages WHERE received >= 1 AND received < 2'), qr/USING INDEX idx_messages_/, 'a day');
	SKIP: {
		skip('SQLite cannot index an expression', 1) if($dbh->{'sqlite_version'} =~ /\A3\.[0-8]\./);
		like($plan->("SELECT * FROM messages WHERE $policy = 'x' AND received >= 1 AND received < 2"),
			qr/idx_messages_policy_received \(<expr>=\? AND received/, 'a domain on a day');
	}

	my $asked = 0;
	my $dns = mock_scoped("${CLASS}::_report_records" => sub { $asked++; return ([ 'v=DMARC1' ], undef) });
	$object->_authorized_recipients('a.example', [ map { { 'address' => "$_\@b.example" } } qw(x y z) ]);
	is($asked, 1, 'one DNS question for one address domain');

	my $built = 0;
	my $build = mock_scoped("${CLASS}::_build_message" => sub { $built++; return '' });
	Mail::DMARC::Reporter::_fit_rua_recipients({}, [ { 'address' => 'a@b' } ]);
	is($built, 0, 'no limit, so no message is built');
	Mail::DMARC::Reporter::_fit_rua_recipients({}, [ map { { 'address' => $_, 'limit' => 9 } } qw(a@b c@d) ]);
	is($built, 1, 'one message for addresses of one length');
};

# Strategy: inputs that made a pattern take quadratic time, and the spaces
# that an override may have before its ";"
subtest 'patterns: long runs and stray spaces' => sub {
	my $run = 200_000;
	my $start = time();
	my @found = Mail::DMARC::Reporter::_rua_recipients('mailto:a@b.example' . (' ' x $run) . 'x,y');
	is_deeply(\@found, [], 'spaces inside an address make it invalid');
	my $resolver = mock_scoped('Net::DNS::Resolver::send' => sub { die ' at ' x ($run / 4) . " line x\n" });
	like((reporter('resolver' => Net::DNS::Resolver->new())->_report_records('a.example', 'b.example'))[1], qr/ line x\z/, 'a long exception');
	cmp_ok(time() - $start, '<', 10, 'both in linear time');

	@found = Mail::DMARC::Reporter::_rua_recipients(" mailto:a\@b.example , mailto:c\@d.example\t");
	is_deeply([ map { $_->{'address'} } @found ], [ 'a@b.example', 'c@d.example' ], 'spaces around URIs');
	@found = Mail::DMARC::Reporter::_apply_override({ 'address' => 'a@x.example' }, 'x.example',
		[ 'v=DMARC1; rua=mailto:b@x.example ; fo=1' ]);
	is_deeply([ map { $_->{'address'} } @found ], [ 'b@x.example' ], 'a space before the semicolon');

	undef $resolver;
	my $other = mock_scoped('Net::DNS::Resolver::send' => sub { die "cannot connect at all at /a/b.pm line 3.\n" });
	like((reporter('resolver' => Net::DNS::Resolver->new())->_report_records('a.example', 'b.example'))[1], qr/: cannot connect at all\z/,
		'only the place thrown from is removed');
};

# Strategy: configuration and code are kept apart, so outside settings win; and
# addresses that a mail program could read as two
subtest 'outside settings and ambiguous addresses' => sub {
	my $chosen = "$dir/chosen";
	local $ENV{'Mail__DMARC__Reporter__db'} = $chosen;
	local $ENV{'Mail__DMARC__Reporter__max_recipients'} = 1000;
	my $object = $CLASS->new('db' => "$dir/passed", 'max_recipients' => 3);
	is($object->{'db'}, $chosen, 'the db from outside wins');
	is($object->{'max_recipients'}, 1000, 'so does the cap');

	foreach my $address ('g:root;x@b.example', 'a;b@b.example', 'a:b@b.example') {
		is(Mail::DMARC::Reporter::_valid_address($address), 0, "refused: $address");
	}
	is(Mail::DMARC::Reporter::_valid_address(q{a.b+c_d=e'f!#$%&*/?^`{|}~@b.example}), 1, 'every atext character');
};

done_testing();
