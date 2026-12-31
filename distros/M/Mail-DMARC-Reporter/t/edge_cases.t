#!/usr/bin/env perl

# Hostile, broken and extreme input, and failures of everything the module
# relies on.  Expectations come from the POD: refuse with a clear message, or
# carry on safely, and never leave half a result behind.
#
# Set EXTENDED_TESTING for the very large payloads.

use strict;
use warnings;

use Test::Most;

BEGIN {
	foreach my $module (qw(Readonly Test::Mockingbird Test::Mockingbird::TimeTravel Test::Permissions Test::Returns)) {
		eval "require $module; 1" or plan(skip_all => "$module is not installed");
	}
}

use Test::Mockingbird qw(mock_core mock_scoped);
use Test::Mockingbird::TimeTravel qw(now freeze_time advance_time with_frozen_time);

# The module must see these before it is compiled.  $fail_pipe_close makes the
# close of a pipe to sendmail report a full disk.
our $fail_pipe_close;
BEGIN {
	# Compile the resolver first: on old Perls the override of close breaks
	# the bareword handle it reads its configuration with
	require Net::DNS;
	Net::DNS::Resolver->new();
}
BEGIN {
	mock_core('time' => sub { return now() });
	mock_core('close' => sub {
		my $close = shift;
		my $is_pipe = $fail_pipe_close && @_ && -p $_[0];
		my $result = @_ ? $close->($_[0]) : $close->();
		return $result unless($is_pipe);
		require Errno;
		$! = Errno::ENOSPC();
		return 0;
	});
}

use Test::Permissions qw(skip_unless_can_revoke with_revoked);
use Test::Returns;
use Readonly;

use DBI;
use Encode qw(decode FB_CROAK);
use Errno qw(EMFILE ENOENT ENOSPC);
use File::Spec;
use File::Temp qw(tempdir);
use IO::Uncompress::Gunzip qw(gunzip);
use MIME::Base64 qw(decode_base64);
use Net::DNS;
use POSIX ();
use lib 'lib', 't/lib';
use CleanEnv;

use FakeSendmail qw(fake_sendmail);
use Mail::DMARC::Reporter;

Readonly::Scalar my $CLASS => 'Mail::DMARC::Reporter';
Readonly::Scalar my $WINDOWS => $^O eq 'MSWin32';
Readonly::Hash my %config => (
	'day' => '2026-12-28',
	'noon' => 1798416000 + 43200,
	'org' => 'Example Receiver',
	'email' => 'dmarc@receiver.example',
	'long' => 30_000,
	'huge' => 100 * 1024 * 1024,
	'many' => 1_000_000,
	'time_limit' => 10,
	'regex_limit' => 5,
);

my $dir = tempdir(CLEANUP => 1);
my $serial = 0;

local $ENV{'HOME'} = $dir;
delete local @ENV{ grep { /\AMail__/ } keys %ENV };

# A test that expects a warning collects it itself
my @warnings;
local $SIG{'__WARN__'} = sub { push @warnings, @_ };

sub dump_state
{
	my ($label, $value) = @_;
	diag("$label: ", explain($value)) if($ENV{'TEST_VERBOSE'});
	return;
}

sub new_path
{
	return "$dir/item" . ++$serial . (shift // '');
}

sub write_file
{
	my ($content, $path) = @_;
	$path //= new_path();
	open(my $fh, '>:raw', $path) or die "Cannot write $path: $!";
	print {$fh} $content;
	close($fh) or die "Cannot write $path: $!";
	return $path;
}

sub errno_text
{
	local $! = shift;
	return "$!";
}

sub record
{
	my %value = (
		'job' => 'j' . ++$serial, 'received' => $config{'noon'}, 'ipaddr' => '192.0.2.1',
		'from' => 'example.org', 'rua' => 'mailto:rua@example.org', 'action' => 2, @_,
	);
	return join('', map { "$_ $value{$_}\n" } grep { defined($value{$_}) }
		qw(job received ipaddr from rua spf dkim action));
}

sub reporter
{
	return $CLASS->new('db' => new_path('.db'));
}

sub loaded
{
	my $reporter = reporter();
	$reporter->import_history(write_file(join('', @_ ? @_ : record())));
	return $reporter;
}

sub send_day
{
	my ($reporter, %args) = @_;
	return $reporter->send_reports(
		'date' => $config{'day'}, 'org_name' => $config{'org'}, 'email' => $config{'email'}, %args,
	);
}

sub preview
{
	return send_day(@_, 'dry_run' => 1)->{'previews'};
}

sub count_of
{
	my ($reporter, $table) = @_;
	my $dbh = DBI->connect("dbi:SQLite:dbname=$reporter->{'db'}", '', '', { 'RaiseError' => 1 });
	return ($dbh->selectrow_array("SELECT COUNT(*) FROM $table"))[0];
}

# Run code that must not take for ever; a hang becomes a failure
sub quickly
{
	my ($seconds, $code, $label) = @_;
	my $ok = eval {
		local $SIG{'ALRM'} = sub { die "timed out\n" };
		alarm($seconds) unless($WINDOWS);
		$code->();
		alarm(0) unless($WINDOWS);
		1;
	};
	my $error = $@;
	alarm(0) unless($WINDOWS);
	ok($ok, $label) or diag($error);
	return;
}

my $good_sendmail = fake_sendmail(new_path('.send'), 'my @mail = <STDIN>;');

# Hostile: no value, empty, zero, references, globs, cycles, NUL, semicolon,
# URI-like text, SQL, and names with spaces, newlines or shell characters
subtest 'database names' => sub {
	my %cycle;
	$cycle{'self'} = \%cycle;
	throws_ok { $CLASS->new(undef) } qr/\Adb is required at /, 'undef';
	throws_ok { $CLASS->new('') } qr/\Adb is required at /, 'empty';
	foreach my $case (
		[ 'array' => [] ], [ 'code' => sub { } ], [ 'cycle' => { 'db' => \%cycle } ],
		[ 'glob' => *STDOUT ], [ 'glob reference' => \*STDOUT ], [ 'NUL' => "$dir/cut\0off" ],
	) {
		my ($label, $value) = @{$case};
		throws_ok { $CLASS->new('db' => $value) } qr/\Adb must be a file name at /, $label;
	}
	ok(!-e "$dir/cut", 'no file with a shortened name');
	throws_ok { $CLASS->new('db' => "$dir/x;dbname=$dir/y") } qr/\Adb must not contain a semicolon at /, 'DSN injection';
	throws_ok { $CLASS->new('db' => $dir) } qr/unable to open database/, 'a directory';
	throws_ok { $CLASS->new('db' => write_file('not a database ' x 100)) } qr/not a database/, 'a junk file';
	lives_ok { $CLASS->new('db' => write_file('')) } 'an empty file becomes a database';

	my @names = ('a b', q{q'uote}, '$(touch pwned)', '`id`', 'a=b', '-rf');
	# Windows does not allow these in a file name
	push @names, q{q"uote}, "new\nline", '|pipe', '>redirect' unless($WINDOWS);
	foreach my $name (@names) {
		my $path = "$dir/$name";
		my $object = $CLASS->new('db' => $path);
		returns_ok($object, { 'type' => 'object' }, 'an object');
		ok(-f $path, 'the file has exactly the name given');
		is($object->import_history(write_file(record(), "$path.history")), 1, 'and works as history too');
		is(send_day($object, 'sendmail' => $good_sendmail)->{'sent'}[0]{'domain'}, 'example.org', 'and sends');
	}
	ok(!-e "$dir/pwned" && !-e 'pwned', 'no shell ran');
};

# Hostile: no path, missing, dangling and looping links, devices, pipes,
# globs, empty and blank files
subtest 'history paths' => sub {
	my $reporter = reporter();
	throws_ok { $reporter->import_history() } qr/\Ahistory path is required at /, 'no argument';
	throws_ok { $reporter->import_history('') } qr/\Ahistory path is required at /, 'empty';
	throws_ok { $reporter->import_history(0) } qr/\ACannot open 0: /, 'zero is a file name';
	throws_ok { $reporter->import_history([]) } qr/\ACannot open ARRAY\(/, 'a reference';
	{
		local $SIG{'__WARN__'} = sub { };
		throws_ok { $reporter->import_history("x\0y") } qr/\ACannot open x/, 'a NUL byte';
	}
	foreach my $content ('', "\n" x 100, " \t \r\n" x 100, "\0" x 4096) {
		my $count = $reporter->import_history(write_file($content));
		returns_ok($count, { 'type' => 'integer', 'min' => 0, 'max' => 0 }, 'nothing to import');
	}
	is($reporter->import_history(File::Spec->devnull()), 0, 'the null device is empty');

	SKIP: {
		skip('no symbolic links or devices', 1) if($WINDOWS);
		my $enoent = errno_text(ENOENT);
		my $dangling = new_path();
		symlink("$dir/nowhere", $dangling) or die "symlink: $!";
		throws_ok { $reporter->import_history($dangling) } qr/\ACannot open \Q$dangling: $enoent\E at /, 'dangling link';
		my $loop = new_path();
		symlink($loop, $loop) or die "symlink: $!";
		throws_ok { $reporter->import_history($loop) } qr/\ACannot open \Q$loop\E: /, 'looping link';

		my $fifo = new_path('.fifo');
		POSIX::mkfifo($fifo, oct(600)) or die "mkfifo: $!";
		foreach my $device (grep { -e } '/dev/urandom', '/dev/zero', $fifo) {
			quickly($config{'time_limit'}, sub {
				throws_ok { $reporter->import_history($device) }
					qr/\ACannot open \Q$device\E: not a regular file at /, "$device is refused";
			}, "$device does not hang");
		}
	}
};

# Hostile: permissions taken away from the history file and the database
subtest 'unreadable and unwritable files' => sub {
	my $reporter = reporter();
	my $history = write_file(record());
	SKIP: {
		skip_unless_can_revoke('read', 1, $dir);
		with_revoked('read' => $history, sub {
			throws_ok { $reporter->import_history($history) } qr/\ACannot open \Q$history\E: /, 'unreadable';
		});
		is($reporter->import_history($history), 1, 'readable again');
	}
	SKIP: {
		skip_unless_can_revoke('write', 1, $dir);
		my $other = write_file(record());
		with_revoked('write' => $reporter->{'db'}, sub {
			throws_ok { $CLASS->new($reporter->{'db'})->import_history($other) }
				qr/readonly database/, 'a read-only database';
		});
		is($reporter->import_history($other), 1, 'nothing was lost');
	}
};

# Hostile: every send argument given the wrong kind of value
subtest 'send_reports arguments' => sub {
	my $reporter = loaded();
	my %cycle;
	$cycle{'self'} = \%cycle;
	foreach my $name (qw(org_name email from sendmail)) {
		foreach my $value ([], \%cycle, sub { }, *STDOUT, \'text') {
			throws_ok { send_day($reporter, $name => $value) } qr/\A$name must be a string at /, "$name reference";
		}
		foreach my $value (undef, '') {
			next if(!defined($value) && ($name eq 'from' || $name eq 'sendmail'));
			throws_ok { send_day($reporter, $name => $value) } qr/\A$name is required at /, "$name missing";
		}
		throws_ok { send_day($reporter, $name => "x\0y") } qr/\A$name contains a control character at /, "$name NUL";
	}
	foreach my $address ('a@b.example ', 'a @b.example', "a\@b.example\r\nBcc: x\@y.example", "\x{100}\@b.example",
		"\xe9\@b.example", '-f@b.example', '<a@b.example>', 'a@b.example,c@d.example', '@b.example', 'a@', 0) {
		throws_ok { send_day($reporter, 'email' => $address) }
			qr/\Aemail (?:is not a valid address|contains a control character)/, 'bad address';
	}
	# Not a date, or not a day that exists
	foreach my $date ('', 0, 'yesterday', '2026-1-1', "2026-12-28\n", ' 2026-12-28', '10000-01-01',
		"\x{662}\x{660}\x{662}\x{666}-12-28", '2026-13-01', '2026-00-10', '2026-02-29', '2100-02-29') {
		my @seen;
		local $SIG{'__WARN__'} = sub { push @seen, @_ };
		throws_ok { send_day($reporter, 'date' => $date) } qr/\A(?:date must be YYYY-MM-DD|Invalid date): /, 'bad date';
		is_deeply(\@seen, [], 'without warnings');
	}
	foreach my $date ('1969-12-31', '1970-01-01', '2000-02-29', '2038-01-19', '9999-12-31') {
		is_deeply(preview($reporter, 'date' => $date), [], "$date is accepted");
	}
	{
		local $SIG{'__WARN__'} = sub { };
		throws_ok { $reporter->send_reports('org_name') } qr/\Aorg_name is required at /, 'an odd number of arguments';
	}
	is(scalar(@{ preview($reporter, 'org_name' => 'first', 'org_name' => '0') }), 1, 'a repeated key: the last wins');
	is_deeply([ $reporter->pending_reports() ], [], 'nothing was done');
};

# Hostile: values that are legal but awkward, and a sendmail that is not one
subtest 'sendmail paths' => sub {
	# An empty file that is not executable must not reach a shell either
	foreach my $program ("$dir/none; touch $dir/pwned", '0', $dir, File::Spec->devnull(), write_file('')) {
		my $reporter = loaded();
		local $SIG{'__WARN__'} = sub { };
		my $failed = send_day($reporter, 'sendmail' => $program)->{'failed'};
		like($failed->[0]{'error'}, qr/\A(?:Cannot run |sendmail failed)/, 'reported, not thrown');
		is(scalar($reporter->pending_reports()), 1, 'and kept for later');
	}
	ok(!-e "$dir/pwned", 'no shell ran');

	# What Haiku does to /dev/null must not happen wherever it can be told
	foreach my $program ($dir, $WINDOWS ? () : File::Spec->devnull()) {
		like(send_day(loaded(), 'sendmail' => $program)->{'failed'}[0]{'error'},
			qr/\ACannot run \Q$program\E: not an executable file\z/, 'refused without being run');
	}
};

# Hostile: invalid UTF-8, markup, control characters and SQL from senders
subtest 'untrusted history content' => sub {
	my $junk = "\xff\xfe\x80<&\"'>\x00\x1b'); DROP TABLE messages; --";
	my $reporter = loaded(
		record('job' => $junk, 'dkim' => "example.org $junk 0"),
		record('job' => $junk, 'from' => "bad\xffname.example"),
		record('job' => $junk, 'received' => '9' x 40),
		record('job' => $junk, 'spf' => '9' x 400, 'action' => '-1'),
	);
	is(count_of($reporter, 'messages'), 2, 'the usable ones are stored, and the table is still there');
	my $report = preview($reporter, 'org_name' => "O\x{fffe}\x{d800} ]]>")->[0];
	my $xml;
	{
		local $SIG{'__WARN__'} = sub { };
		my $gzip = decode_base64($report->{'content'});
		gunzip(\$gzip => \$xml) or die 'gunzip failed';
	}
	dump_state('xml', $xml);
	my $text;
	lives_ok { $text = decode('UTF-8', $xml, FB_CROAK) } 'the XML is valid UTF-8';
	unlike($text, qr/[^\x09\x0a\x0d\x20-\x{d7ff}\x{e000}-\x{fffd}\x{10000}-\x{10ffff}]/, 'and legal XML');
	unlike($text, qr/DROP TABLE messages;[^<]*<(?!\/)/, 'markup stays text');
};

# Hostile: long runs that could make a pattern backtrack
subtest 'long repetitive input' => sub {
	my $run = $config{'long'};
	my $history = join('',
		record('from' => ('a-' x $run) . '.example'),
		record('received' => '1' . (' ' x $run) . '1'),
		record('job' => 'x' . (' ' x $run) . 'x'),
		record('from' => 'b.example', 'rua' => 'mailto:a@b.example' . (' ' x $run) . 'x'),
		record('from' => 'c.example', 'rua' => 'mailto:a@c.example!' . ('1' x $run) . 'x'),
		record('from' => 'd.example', 'rua' => 'mailto:' . ('@' x $run)),
		record('from' => 'e.example', 'rua' => ',' x $run),
		('k' x $run) . (' ' x $run) . "v\n",
	);
	my $reporter = reporter();
	quickly($config{'regex_limit'}, sub {
		$reporter->import_history(write_file($history));
		preview($reporter);
	}, 'handled quickly');
};

# Hostile: $_ and the calling context
subtest 'context and $_' => sub {
	my $path = write_file(record());
	local $_ = 'keep';
	my @object = reporter();
	is(scalar(@object), 1, 'new in list context is one object');
	my @count = $object[0]->import_history($path);
	is_deeply(\@count, [1], 'import_history in list context');
	my @result = send_day($object[0], 'sendmail' => "$dir/none");
	is(scalar(@result), 1, 'send_reports in list context is one hash');
	is(scalar($object[0]->pending_reports()), 1, 'scalar context counts');
	is(($object[0]->pending_reports())[0]{'status'}, 'failed', 'list context lists');
	is($_, 'keep', '$_ is untouched');
};

# An error object that is false, so that the module has nothing to report
{
	package Local::False;
	use overload 'bool' => sub { return $_[0]{'was'} }, 'fallback' => 1;
}

# Hostile: the database fails, fills up, or is locked by someone else
subtest 'database failures' => sub {
	my $reporter = reporter();
	my $history = write_file(record() . record());
	foreach my $case (
		[ 'DBI::st::execute', 'database or disk is full' ],
		[ 'DBI::db::commit', 'disk I/O error' ],
		[ 'DBI::db::selectrow_hashref', 'server has gone away' ],
	) {
		my ($method, $error) = @{$case};
		{
			my $broken = mock_scoped($method => sub { die "$error\n" });
			throws_ok { $reporter->import_history($history) } qr/\A\Q$error\E\n\z/, $error;
		}
		is(count_of($reporter, 'messages') + count_of($reporter, 'import_state'), 0, 'nothing was stored');
	}
	{
		# A failure that says nothing: undef, 0 and an empty string
		foreach my $nothing (undef, 0, '') {
			my $broken = mock_scoped('DBI::db::commit' => sub { die bless({ 'was' => $nothing }, 'Local::False') });
			throws_ok { $reporter->import_history($history) } qr/\ACannot import history at /, 'a silent failure';
		}
	}

	my $other = DBI->connect("dbi:SQLite:dbname=$reporter->{'db'}", '', '', { 'RaiseError' => 1 });
	$other->do('BEGIN EXCLUSIVE');
	quickly($config{'time_limit'} * 2, sub {
		throws_ok { $reporter->import_history($history) } qr/locked/, 'a locked database is an error';
	}, 'and gives up');
	$other->do('ROLLBACK');
	is($reporter->import_history($history), 2, 'the same object recovers');

	{
		my $broken = mock_scoped('DBI::db::selectall_arrayref' => sub { die "connection dropped\n" });
		throws_ok { $reporter->pending_reports() } qr/\Aconnection dropped\n\z/, 'pending_reports';
		throws_ok { send_day($reporter, 'sendmail' => $good_sendmail) } qr/\Aconnection dropped\n\z/, 'send_reports';
	}
	is(scalar(@{ send_day($reporter, 'sendmail' => $good_sendmail)->{'sent'} }), 1, 'and recovers');
};

# Hostile: DNS and compression hand back nothing, as a failing library might
subtest 'upstream returns nothing' => sub {
	foreach my $nothing (undef, 0, '') {
		my $reporter = loaded(record('rua' => 'mailto:x@third.example'));
		my $dns = mock_scoped('Net::DNS::Resolver::send' => sub { return $nothing });
		my $result = send_day($reporter, 'sendmail' => $good_sendmail);
		like($result->{'failed'}[0]{'error'}, qr/\ADNS lookup of \S+ failed: [^;]+; run again/, 'DNS, with a reason');
		is(count_of($reporter, 'reports'), 0, 'nothing recorded');

		my $gzip = mock_scoped("${CLASS}::gzip" => sub { return $nothing });
		throws_ok { preview(loaded()) } qr/\ACannot compress report: /, 'gzip';
	}
};

# Hostile: the disk fills while the mail is being handed over, or the history
# file shrinks while it is being read
subtest 'writes and reads that fail part way' => sub {
	SKIP: {
		skip('pipes are not detectable here', 1) if($WINDOWS);
		my $reporter = loaded();
		{
			local $fail_pipe_close = 1;
			like(send_day($reporter, 'sendmail' => $good_sendmail)->{'failed'}[0]{'error'},
				qr/\Asendmail failed/, 'a full disk is a failure');
		}
		is(send_day($reporter, 'sendmail' => $good_sendmail)->{'sent'}[0]{'retried'}, 1, 'sent again later');
	}

	my $reporter = reporter();
	my $path = write_file(record() . record());
	{
		my $shrink = mock_scoped("${CLASS}::_insert_record" => sub { write_file('', $path); return 1 });
		SKIP: {
			skip('an open file cannot be rewritten here', 1) if($WINDOWS);
			throws_ok { $reporter->import_history($path) }
				qr/\ACannot read \Q$path\E: unexpected end of file at /, 'unexpected end of file';
		}
	}
	is(count_of($reporter, 'import_state'), 0, 'no position was saved');
};

# Hostile: a fake clock at midnight, leap days and new year, and a long wait
# before a retry
subtest 'the passage of time' => sub {
	foreach my $case (
		[ '2028-03-01T00:00:00Z', '2028-02-29' ],
		[ '2027-01-01T00:00:00Z', '2026-12-31' ],
		[ '2026-12-29T23:59:59Z', '2026-12-28' ],
	) {
		my ($clock, $yesterday) = @{$case};
		with_frozen_time($clock => sub {
			my ($year, $month, $day) = split(/-/, $yesterday);
			require Time::Local;
			my $noon = Time::Local::timegm(0, 0, 12, $day, $month - 1, $year);
			my $reporter = loaded(record('received' => $noon));
			my $result = $reporter->send_reports('org_name' => $config{'org'}, 'email' => $config{'email'}, 'dry_run' => 1);
			is(scalar(@{ $result->{'previews'} }), 1, "at $clock, yesterday is $yesterday");
		});
	}

	freeze_time('2026-12-29T00:00:00Z');
	my $reporter = loaded();
	send_day($reporter, 'sendmail' => "$dir/none");
	advance_time(400 => 'days');
	my $result = send_day($reporter, 'sendmail' => $good_sendmail);
	is($result->{'sent'}[0]{'retried'}, 1, 'an old failed report is still retried');
	Test::Mockingbird::TimeTravel::restore_all();
};

# Hostile: no file descriptors left.  Only a child process is limited.
subtest 'out of file descriptors' => sub {
	plan(skip_all => 'needs fork and resource limits') if($WINDOWS || !eval { require BSD::Resource; 1 });

	my $reporter_path = new_path('.db');
	my $history = write_file(record());
	$CLASS->new($reporter_path);
	pipe(my $read, my $write) or die "pipe: $!";
	my $pid = fork() // die "fork: $!";
	if(!$pid) {
		close($read);
		my $reporter = $CLASS->new($reporter_path);
		my $count_open = sub { my @open = glob('/proc/self/fd/*'); return scalar(@open) };
		my $before = $count_open->();
		my ($soft, $hard) = BSD::Resource::getrlimit(BSD::Resource::RLIMIT_NOFILE());
		open(my $probe, '<', File::Spec->devnull()) or POSIX::_exit(1);
		my $limit = fileno($probe);
		close($probe);
		BSD::Resource::setrlimit(BSD::Resource::RLIMIT_NOFILE(), $limit, $hard) or POSIX::_exit(2);
		my @errors;
		push @errors, eval { $reporter->import_history($history); 1 } ? 'no error' : $@ for 1 .. 3;
		BSD::Resource::setrlimit(BSD::Resource::RLIMIT_NOFILE(), $soft, $hard);
		my $leaked = $count_open->() - $before;
		my $count = $reporter->import_history($history);
		print {$write} "$leaked\n$count\n", @errors;
		close($write);
		POSIX::_exit(0);
	}
	close($write);
	chomp(my @said = <$read>);
	waitpid($pid, 0);
	dump_state('child', \@said);
	my ($leaked, $count, @errors) = @said;
	my $emfile = errno_text(EMFILE);
	is(scalar(@errors), 3, 'every attempt failed');
	like($_, qr/\ACannot open \Q$history: $emfile\E at /, 'clearly') foreach(@errors);
	is($leaked, 0, 'no handle was left open');
	is($count, 1, 'it works again once handles are free');
};

# Hostile: more addresses, lines and entries than any honest domain needs
subtest 'limits' => sub {
	my $rua = join(',', map { "mailto:r$_\@example.org" } 1 .. 50);
	my $recipients = sub { return scalar(split(/, /, preview(@_)->[0]{'recipients'})) };
	is($recipients->(loaded(record('rua' => $rua))), 10, 'ten addresses by default');
	my $reporter = $CLASS->new('db' => new_path('.db'), 'max_recipients' => 2);
	$reporter->import_history(write_file(record('rua' => $rua)));
	is($recipients->($reporter), 2, 'or as many as asked');
	foreach my $bad (0, -1, 1.5, 'many', '', []) {
		throws_ok { $CLASS->new('db' => ':memory:', 'max_recipients' => $bad) }
			qr/\Amax_recipients must be a positive whole number at /, 'bad limit';
	}

	my $long = 'x' x 70_000;
	$reporter = loaded(record('rua' => "mailto:$long\@example.org"), record('from' => 'b.example'));
	is(count_of($reporter, 'messages'), 2, 'an over-long line does not lose the message');
	is(count_of($reporter, "messages WHERE rua <> ''"), 1, 'but is ignored');
	$reporter = loaded(record('dkim' => "d.example s 0\n" . join("\n", ('dkim d.example s 0') x 500)));
	is(count_of($reporter, 'signatures'), 100, 'signatures are limited');

	# An over-long line that is still being written waits, like any other
	my $path = write_file(record() . "job late\nrua $long");
	$reporter = reporter();
	is($reporter->import_history($path), 1, 'the finished record');
	open(my $fh, '>>:raw', $path) or die "Cannot write $path: $!";
	print {$fh} "\n", record();
	close($fh);
	is($reporter->import_history($path), 1, 'then the next, from the right place');
};

# Hostile: an outside address that changes its mind, or DNS that fails, while
# a report is waiting to be sent again
subtest 'retries ask permission again' => sub {
	my $answer = 'yes';
	my $dns = mock_scoped('Net::DNS::Resolver::send' => sub {
		my (undef, $name, $type) = @_;
		my $packet = Net::DNS::Packet->new($name, $type);
		$packet->header->rcode($answer eq 'broken' ? 'SERVFAIL' : 'NOERROR');
		$packet->push('answer', Net::DNS::RR->new(qq{$name 60 IN TXT "v=DMARC1"})) if($answer eq 'yes');
		return $packet;
	});
	my $reporter = loaded(record('rua' => 'mailto:x@third.example'));
	send_day($reporter, 'sendmail' => "$dir/none");

	$answer = 'broken';
	like(send_day($reporter, 'sendmail' => $good_sendmail)->{'failed'}[0]{'error'},
		qr/\ADNS lookup of \S+ failed: SERVFAIL\z/, 'DNS cannot say');
	is(scalar($reporter->pending_reports()), 1, 'so the report waits');

	$answer = 'no';
	my $result = send_day($reporter, 'sendmail' => $good_sendmail);
	is($result->{'skipped'}[0]{'reason'}, 'external rua address not authorized', 'permission withdrawn');
	is_deeply($result->{'sent'}, [], 'nothing is sent');
	is(scalar($reporter->pending_reports()), 0, 'and it is not tried again');
};

# Hostile: other users of the machine, and settings planted in the environment
subtest 'files and settings' => sub {
	{
		local $ENV{'Mail__DMARC__Reporter__resolver'} = 'text';
		isa_ok(reporter()->{'resolver'}, 'Net::DNS::Resolver', 'the resolver');
	}
	SKIP: {
		skip('no file permissions here', 3) if($WINDOWS);
		my $mask = umask(0);
		my $reporter = loaded();
		is(umask(), 0, 'the umask of the caller is restored');
		umask($mask);
		foreach my $file ($reporter->{'db'}, "$reporter->{'db'}.import.lock") {
			is((stat($file))[2] & oct(77), 0, 'only the owner may use it');
		}
	}
};

# Very large payloads
subtest 'very large input' => sub {
	plan(skip_all => 'set EXTENDED_TESTING to run') unless($ENV{'EXTENDED_TESTING'});

	my $reporter = reporter();
	is($reporter->import_history(write_file('x' x $config{'huge'})), 0, 'one huge unfinished line');
	is($reporter->import_history(write_file(('x' x $config{'huge'}) . "\n" . record())), 1, 'one huge junk line');
	is($reporter->import_history(write_file(("junk\n" x $config{'many'}) . record())), 1, 'a million lines');
	throws_ok { send_day($reporter, 'email' => 'a' x $config{'huge'}) }
		qr/\Aemail is not a valid address: /, 'a huge argument';
};

is_deeply(\@warnings, [], 'no unexpected warnings') or diag(@warnings);
done_testing();
