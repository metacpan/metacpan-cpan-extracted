#!/usr/bin/env perl

# End-to-end tests: history file, to SQLite, to reports, to sendmail, written
# only from the POD.  The database, filesystem and programs are real.  DNS is
# answered here, and sendmail is a small program that records what it is given.

use strict;
use warnings;

use Test::Most;

BEGIN {
	foreach my $module (qw(Readonly Test::Mockingbird Test::Permissions Test::Returns Test::Without::Module)) {
		eval "require $module; 1" or plan(skip_all => "$module is not installed");
	}
}

use Test::Mockingbird;
use Test::Permissions qw(can_revoke_create can_revoke_search with_revoked);
use Test::Returns;
use Readonly;

use DBI;
use File::Temp qw(tempdir);
use IO::Uncompress::Gunzip qw(gunzip);
use MIME::Base64 qw(decode_base64);
use Net::DNS;
use lib 'lib', 't/lib';
use CleanEnv;

use FakeSendmail qw(fake_sendmail);

Readonly::Scalar my $CLASS => 'Mail::DMARC::Reporter';
Readonly::Hash my %config => (
	'day' => '2026-12-28',
	'noon' => 1798416000 + 43200,
	'next_day' => '2026-12-29',
	'seconds_per_day' => 86400,
	'org' => 'Example Receiver',
	'email' => 'dmarc@receiver.example',
	'ip' => '192.0.2.1',
);

my $dir = tempdir(CLEANUP => 1);
my $serial = 0;

# Nothing from the person running the tests may change what is tested
local $ENV{'HOME'} = $dir;
delete local @ENV{ grep { /\A(?:Mail__|DMARC_|FAKE_SENDMAIL)/ || $_ eq 'SENDMAIL' } keys %ENV };

# No step of any workflow may warn unless a test expects it
my @warnings;
local $SIG{'__WARN__'} = sub { push @warnings, @_ };

use_ok($CLASS);

sub dump_state
{
	my ($label, $value) = @_;
	diag("$label: ", explain($value)) if($ENV{'TEST_VERBOSE'});
	return;
}

sub new_path
{
	my $suffix = shift // '';
	return "$dir/item" . ++$serial . $suffix;
}

sub write_to
{
	my ($mode, $path, @content) = @_;
	open(my $fh, $mode, $path) or die "Cannot write $path: $!";
	print {$fh} @content;
	close($fh) or die "Cannot write $path: $!";
	return $path;
}

sub slurp
{
	my $path = shift;
	return '' unless(-e $path);
	open(my $fh, '<', $path) or die "Cannot read $path: $!";
	local $/;
	return <$fh> // '';
}

# One message as OpenDMARC would write it
sub record
{
	my %override = @_;
	my $domain = $override{'from'} // 'example.org';
	my %value = (
		'job' => 'job' . ++$serial, 'reporter' => 'mx.receiver.example',
		'received' => $config{'noon'}, 'ipaddr' => $config{'ip'}, 'from' => $domain,
		'mfrom' => lc($domain), 'spf' => 0, 'rua' => "mailto:dmarc\@\L$domain",
		'align_dkim' => 4, 'align_spf' => 4, 'action' => 2, %override,
	);
	return join('', map { "$_ $value{$_}\n" } grep { defined($value{$_}) }
		qw(job reporter received ipaddr from mfrom spf rua align_dkim align_spf action));
}

sub history
{
	# Byte for byte, so that a test chooses its own line endings
	return write_to('>:raw', new_path('.dat'), @_);
}

# A sendmail that appends each message to a file, or fails for chosen addresses
sub mailer
{
	my %option = @_;
	my $mail = new_path('.mail');
	my $refuse = $option{'refuse'} // '(?!)';
	my $program = fake_sendmail(new_path('.send'), <<"PERL");
local \$/;
my \$message = <STDIN>;
exit(75) if(\$message =~ /^To: .*(?:$refuse)/m);
open(my \$fh, '>>', q{$mail}) or die "open: \$!";
print {\$fh} "===MESSAGE===\\n", \$message;
PERL
	return ($program, sub { return grep { length } split(/^===MESSAGE===\n/m, slurp($mail)) });
}

# The XML attached to a report email
sub attached_xml
{
	my $mail = shift;
	my ($base64) = $mail =~ /Content-Transfer-Encoding: base64\n\n(.*?)\n--/s;
	my $gzip = decode_base64($base64 // '');
	my $xml;
	gunzip(\$gzip => \$xml) or return '';
	return $xml;
}

sub send_day
{
	my ($reporter, %args) = @_;
	my $result = $reporter->send_reports(
		'date' => $config{'day'}, 'org_name' => $config{'org'}, 'email' => $config{'email'}, %args,
	);
	dump_state('result', $result);
	returns_ok($result, { 'type' => 'hashref' }, 'a result hash');
	return $result;
}

sub domains
{
	my ($result, $list) = @_;
	return [ map { $_->{'domain'} } @{ $result->{$list} } ];
}

{
	# A DNS server: for each name a list of TXT strings, an rcode, or a
	# subroutine that misbehaves; any other name does not exist
	package Local::DNS;

	sub new
	{
		my ($class, %zone) = @_;
		return bless { 'zone' => \%zone, 'asked' => [] }, $class;
	}

	sub errorstring { return 'query timed out' }

	sub send
	{
		my ($self, $name, $type) = @_;
		push @{ $self->{'asked'} }, $name;
		my $answer = exists($self->{'zone'}{$name}) ? $self->{'zone'}{$name} : 'NXDOMAIN';
		return $answer->() if(ref($answer) eq 'CODE');
		return undef if($answer eq 'TIMEOUT');

		my $packet = Net::DNS::Packet->new($name, $type);
		$packet->header->rcode(ref($answer) ? 'NOERROR' : $answer);
		if(ref($answer)) {
			$packet->push('answer', Net::DNS::RR->new(qq{$name 60 IN TXT "$_"})) foreach(@{$answer});
		}
		return $packet;
	}
}

# Strategy: a brand new user calls things in the "wrong" order with nothing set up
subtest 'first use, in any order' => sub {
	my $reporter = new_ok($CLASS => [ 'db' => new_path('.db') ]);
	my @pending = $reporter->pending_reports();
	is_deeply(\@pending, [], 'nothing pending before anything is done');

	my ($program, $mail) = mailer();
	is_deeply(send_day($reporter, 'sendmail' => $program),
		{ 'sent' => [], 'failed' => [], 'skipped' => [], 'previews' => [] }, 'sending before importing does nothing');
	is($reporter->import_history(history()), 0, 'an empty history file');
	is(scalar($reporter->pending_reports()), 0, 'still nothing');
	is_deeply([ $mail->() ], [], 'no mail');

	throws_ok { $reporter->send_reports() } qr/\Aorg_name is required at /, 'no arguments at all';
	throws_ok { $reporter->send_reports('org_name' => $config{'org'}) } qr/\Aemail is required at /, 'half of them';
	throws_ok { $reporter->import_history(new_path()) } qr/\ACannot open .+: /, 'no such history';
	throws_ok { $CLASS->new() } qr/\AUsage: /, 'a new object needs a database';
};

# Strategy: follow messages the whole way, adding more between runs
subtest 'import, preview, send, and send again' => sub {
	my $reporter = $CLASS->new(new_path('.db'));
	my $history = history(record(), record(), record('ipaddr' => '198.51.100.7', 'align_dkim' => 5, 'align_spf' => 5, 'action' => 4));
	my $count = $reporter->import_history($history);
	returns_ok($count, { 'type' => 'integer', 'min' => 0 }, 'a count');
	is($count, 3, 'three imported');
	is($reporter->import_history($history), 0, 'and only once');

	my ($program, $mail) = mailer();
	my $preview = send_day($reporter, 'sendmail' => $program, 'dry_run' => 1)->{'previews'}[0];
	is($preview->{'message_count'}, 3, 'the preview covers them all');
	is_deeply([ $mail->() ], [], 'a dry run mails nothing');

	my $sent = send_day($reporter, 'sendmail' => $program)->{'sent'}[0];
	is($sent->{'message_count'}, 3, 'sent');
	my ($message) = $mail->();
	like($message, qr/^To: dmarc\@example\.org$/m, 'to the rua address');
	my $xml = attached_xml($message);
	like($xml, qr/<report_id>\Q$sent->{'report_id'}\E</, 'the mail carries the report that was returned');
	is_deeply([ sort($xml =~ /<count>(\d+)</g) ], [ 1, 2 ], 'messages are grouped');

	write_to('>>:raw', $history, record());
	is($reporter->import_history($history), 1, 'only the new line is imported');
	is(send_day($reporter, 'sendmail' => $program)->{'sent'}[0]{'message_count'}, 1, 'only the new message is reported');
	is(send_day($reporter, 'sendmail' => $program)->{'sent'}[0], undef, 'nothing left');
	is(scalar($mail->()), 2, 'two emails in all');
};

# Strategy: OpenDMARC is part way through a line, then the log is rotated
subtest 'a growing, rotated and truncated history file' => sub {
	my $reporter = $CLASS->new('db' => new_path('.db'));
	my $next = record();
	my ($head, $tail) = $next =~ /\A(.*?)(action 2\n)\z/s;
	my $history = history(record(), $head);
	is($reporter->import_history($history), 1, 'the unfinished record waits');
	write_to('>>:raw', $history, $tail);
	is($reporter->import_history($history), 1, 'and arrives once finished');

	rename($history, new_path('.old')) or die "rename: $!";
	write_to('>:raw', $history, record());
	is($reporter->import_history($history), 1, 'a new file is read from the start');
	write_to('>:raw', $history, record(), record(), record(), record());
	is($reporter->import_history($history), 4, 'so is a rewritten one');
	is(send_day($reporter, 'dry_run' => 1)->{'previews'}[0]{'message_count'}, 7, 'all seven, once each');
};

# Strategy: sendmail is down, the program restarts, and sendmail recovers
subtest 'a failed delivery survives a restart' => sub {
	my $db = new_path('.db');
	my ($broken) = mailer('refuse' => 'example');
	my ($working, $mail) = mailer();
	my $failed;
	{
		my $reporter = $CLASS->new('db' => $db);
		$reporter->import_history(history(record()));
		$failed = send_day($reporter, 'sendmail' => $broken)->{'failed'}[0];
		is($failed->{'error'}, 'sendmail failed with status 75', 'the failure is returned');
		is(($reporter->pending_reports())[0]{'status'}, 'failed', 'and remembered');
	}
	my $reporter = $CLASS->new('db' => $db);
	my $result = send_day($reporter, 'sendmail' => $working, 'date' => $config{'next_day'});
	is($result->{'sent'}[0]{'report_id'}, $failed->{'report_id'}, 'the same report is retried');
	is($result->{'sent'}[0]{'retried'}, 1, 'and marked as a retry');
	is(scalar($reporter->pending_reports()), 0, 'no longer pending');
	is(scalar($mail->()), 1, 'mailed once');
};

# Strategy: one bad address must not hold up other domains or repeat good mail
subtest 'partial failure across domains and recipients' => sub {
	my $reporter = $CLASS->new('db' => new_path('.db'));
	$reporter->import_history(history(
		record('from' => 'a.example'),
		record('from' => 'b.example', 'rua' => 'mailto:one@b.example,mailto:two@b.example'),
		record('from' => 'c.example'),
	));
	my ($flaky, $first) = mailer('refuse' => 'two\@b');
	my $result = send_day($reporter, 'sendmail' => $flaky);
	is_deeply(domains($result, 'sent'), [ 'a.example', 'c.example' ], 'the others go');
	is_deeply(domains($result, 'failed'), [ 'b.example' ], 'one fails');
	is(scalar($first->()), 3, 'including the first address of the failed one');

	my ($working, $second) = mailer();
	send_day($reporter, 'sendmail' => $working);
	my @retried = $second->();
	is(scalar(@retried), 1, 'one email on retry');
	like($retried[0], qr/^To: two\@b\.example$/m, 'to the address that missed it');
};

# Strategy: several objects, used in turn, must not share anything
subtest 'independent objects' => sub {
	my @dns = (Local::DNS->new('a.example._report._dmarc.third.example' => [ 'v=DMARC1' ]), Local::DNS->new());
	my @reporters = map { new_ok($CLASS => [ 'db' => new_path('.db'), 'resolver' => $_ ]) } @dns;
	my @memory = map { new_ok($CLASS => [ ':memory:' ]) } 1 .. 2;

	$reporters[$_]->import_history(history(record('from' => 'a.example', 'rua' => 'mailto:x@third.example'))) foreach(0, 1);
	$memory[0]->import_history(history(record('from' => 'memory.example')));

	is_deeply(domains(send_day($reporters[0], 'dry_run' => 1), 'previews'), ['a.example'], 'the first may send');
	is_deeply(domains(send_day($reporters[1], 'dry_run' => 1), 'skipped'), ['a.example'], 'the second, with its own DNS, may not');
	is_deeply([ map { scalar(@{ $_->{'asked'} }) } @dns ], [ 1, 1 ], 'each used only its own resolver');
	is_deeply(domains(send_day($memory[1], 'dry_run' => 1), 'previews'), [], 'memory databases are separate');

	# Two objects on one database, as with two cron jobs
	my $db = new_path('.db');
	my ($one, $two) = map { $CLASS->new('db' => $db) } 1 .. 2;
	my $history = history(record());
	is($one->import_history($history) + $two->import_history($history), 1, 'imported once between them');
	my ($program, $mail) = mailer();
	send_day($_, 'sendmail' => $program) foreach($one, $two);
	is(scalar($mail->()), 1, 'and reported once');
};

# Strategy: every kind of DNS outage, next to a domain that needs no DNS
subtest 'DNS outages do not spread' => sub {
	my %fault = (
		'timeout.example' => [ 'TIMEOUT', 'query timed out' ],
		'servfail.example' => [ 'SERVFAIL', 'SERVFAIL' ],
		'dies.example' => [ sub { die "socket error\n" }, 'socket error' ],
		'junk.example' => [ sub { return 'not a packet' }, qr/.+/ ],
		'halfjunk.example' => [ sub { return bless({}, 'Local::Broken') }, qr/.+/ ],
	);
	my %zone = map { ("$_._report._dmarc.third.example" => $fault{$_}[0]) } keys %fault;
	my $dns = Local::DNS->new(%zone);
	my $reporter = $CLASS->new('db' => new_path('.db'), 'resolver' => $dns);
	$reporter->import_history(history(
		map({ record('from' => $_, 'rua' => 'mailto:x@third.example') } sort keys %fault),
		record('from' => 'z.example'),
	));

	my ($program, $mail) = mailer();
	my $result;
	lives_ok { $result = send_day($reporter, 'sendmail' => $program) } 'no outage is fatal';
	is_deeply(domains($result, 'sent'), ['z.example'], 'the healthy domain is sent');
	is_deeply(domains($result, 'failed'), [ sort keys %fault ], 'each affected domain is listed');
	foreach my $failed (@{ $result->{'failed'} }) {
		my $reason = $fault{ $failed->{'domain'} }[1];
		$reason = ref($reason) ? $reason : qr/\Q$reason\E/;
		like($failed->{'error'},
			qr/\ADNS lookup of \Q$failed->{'domain'}\E\._report\._dmarc\.third\.example failed: $reason; run again with date $config{'day'}\z/,
			"$failed->{'domain'}: message");
		ok(!exists($failed->{'report_id'}), 'no report was built');
	}
	is(scalar($reporter->pending_reports()), 0, 'and nothing recorded');

	# The server recovers
	$dns->{'zone'} = { map { ($_ => [ 'v=DMARC1' ]) } keys %zone };
	is_deeply(domains(send_day($reporter, 'sendmail' => $program), 'sent'), [ sort keys %fault ], 'all go on the next run');
	is(scalar($mail->()), 1 + keys(%fault), 'one email each');
};

# Strategy: hostile history lines, which anyone who sends mail can influence
subtest 'raw and malformed history' => sub {
	my $reporter = $CLASS->new('db' => new_path('.db'), 'resolver' => Local::DNS->new());
	my $long = ('x' x 70) . '.example';
	my $messy = record('from' => 'MiXeD.Example.', 'rua' => 'MAILTO:dmarc@mixed.example!10M');
	$messy =~ s/\n/\r\n/g;
	my $history = history(
		"\x00\xff garbage\n\nunknown key\njob\n", $messy,
		record('from' => 'not a domain'), record('ipaddr' => 'nowhere'), record('received' => 'yesterday'),
		record('from' => 'bad.example', 'rua' => "mailto:x\@a..b.example, mailto:y\@$long, mailto:<z>, junk"),
	);
	is($reporter->import_history($history), 2, 'only the usable records');
	my $result = send_day($reporter, 'dry_run' => 1);
	is_deeply(domains($result, 'previews'), ['mixed.example'], 'names are normalised');
	is($result->{'previews'}[0]{'recipients'}, 'dmarc@mixed.example', 'so is the address');
	is_deeply(domains($result, 'skipped'), ['bad.example'], 'impossible addresses are not used');
};

# Strategy: non-ASCII text and yesterday as the default day
subtest 'omitted and unusual arguments' => sub {
	my $reporter = $CLASS->new({ 'db' => new_path('.db') });
	$reporter->import_history(history(record('received' => time() - $config{'seconds_per_day'})));
	my $org = "Soci\x{e9}t\x{e9} <&>";
	my ($program, $mail) = mailer();
	my $result = $reporter->send_reports('org_name' => $org, 'email' => $config{'email'}, 'sendmail' => $program);
	is(scalar(@{ $result->{'sent'} }), 1, 'yesterday is the default');
	my ($message) = $mail->();
	like($message, qr/\AFrom: \Q$config{'email'}\E\n/, 'from defaults to email');
	like(attached_xml($message), qr{<org_name>Soci\xc3\xa9t\xc3\xa9 &lt;&amp;&gt;</org_name>}, 'encoded and escaped');
};

# Strategy: watch, without replacing, the calls made to other modules
subtest 'calls to other modules' => sub {
	my @spies = map { spy($_) } qw(Object::Configure::configure Mail::DMARC::Reporter::gzip);
	my $dns = Local::DNS->new();
	my $asked = spy('Local::DNS::send');
	my $db = new_path('.db');
	my $reporter = $CLASS->new('db' => $db, 'resolver' => $dns);
	$reporter->import_history(history(record('rua' => 'mailto:x@third.example,mailto:y@example.org')));
	send_day($reporter, 'dry_run' => 1);

	my ($configure, $gzip) = map { [ $_->() ] } @spies;
	my @queries = $asked->();
	restore_all();
	is($configure->[0][1], $CLASS, 'configuration is looked up for this class');
	is($configure->[0][2]{'db'}, $db, 'with the arguments');
	is(scalar(@{$gzip}), 1, 'the report is compressed once');
	is_deeply([ map { [ @{$_}[2, 3] ] } @queries ],
		[ [ 'example.org._report._dmarc.third.example', 'TXT' ] ], 'DNS is asked only about the outside address');
};

# Strategy: the documented ways to change settings without changing code
subtest 'configuration from outside' => sub {
	my $chosen = new_path('.db');
	{
		local $ENV{'Mail__DMARC__Reporter__db'} = $chosen;
		my $reporter = $CLASS->new('db' => new_path('.db'));
		$reporter->import_history(history(record()));
	}
	is(send_day($CLASS->new('db' => $chosen), 'dry_run' => 1)->{'previews'}[0]{'message_count'}, 1,
		'an environment variable replaces the argument');

	# Older versions of Object::Configure name the class as a section
	# (Mail__DMARC__Reporter), not as a Perl package (Mail::DMARC::Reporter)
	(my $section = $CLASS) =~ s/::/__/g;
	throws_ok { $CLASS->new('db' => ':memory:', 'config_file' => new_path('.yml')) }
		qr/(?:\Q$CLASS\E|\Q$section\E): .+/, 'a named file that is missing is an error';
};

# Strategy: run a workflow with each optional parser of Object::Configure hidden
subtest 'without optional modules' => sub {
	my $script = write_to('>', new_path('.pl'), <<'PERL');
use strict;
use warnings;
use Mail::DMARC::Reporter;
my ($db, $history) = @ARGV;
my $reporter = Mail::DMARC::Reporter->new('db' => $db);
print $reporter->import_history($history), "\n";
my $result = $reporter->send_reports('date' => '2026-12-28', 'org_name' => 'o',
	'email' => 'a@b.example', 'dry_run' => 1);
print scalar(@{ $result->{'previews'} }), "\n";
PERL
	foreach my $hidden ([], ['YAML::XS'], ['CHI'], [ 'YAML::XS', 'CHI' ]) {
		my @without = @{$hidden} ? ('-MTest::Without::Module=' . join(',', @{$hidden})) : ();
		open(my $out, '-|', $^X, '-Ilib', @without, $script, new_path('.db'), history(record()))
			or die "Cannot run $^X: $!";
		is_deeply([ <$out> ], [ "1\n", "1\n" ], 'works without: ' . (join(', ', @{$hidden}) || 'nothing'));
		ok(close($out), 'and exits cleanly');
	}
};

# Strategy: the two programs, as cron would run them
subtest 'command line programs' => sub {
	my $db = new_path('.db');
	my ($program, $mail) = mailer();
	my $run = sub {
		open(my $out, '-|', $^X, '-Ilib', @_) or die "Cannot run $^X: $!";
		my $text = do { local $/; <$out> };
		close($out);
		return ($? >> 8, $text // '');
	};
	my ($status, $text) = $run->('bin/dmarc-import-history', '--history', history(record()), '--db', $db);
	is($status, 0, 'import succeeds');
	like($text, qr/\AImported 1 message from /, 'and says so');

	local @ENV{qw(DMARC_DB DMARC_ORG_NAME DMARC_EMAIL SENDMAIL)} = ($db, $config{'org'}, $config{'email'}, $program);
	($status, $text) = $run->('bin/dmarc-send-reports', '--date', $config{'day'});
	is($status, 0, 'send succeeds, configured by the environment');
	like($text, qr/\ASent report for example\.org to dmarc\@example\.org /, 'and says so');
	is(scalar($mail->()), 1, 'one email');
};

# Strategy: take away permission to create files, then give it back
subtest 'a directory that refuses new files' => sub {
	my $locked = new_path();
	mkdir($locked) or die "mkdir: $!";
	plan(skip_all => 'cannot revoke create permission here') unless(can_revoke_create($dir));

	with_revoked('create' => $locked, sub {
		throws_ok { $CLASS->new('db' => "$locked/new.db") } qr/unable to open database/, 'no database can be made';
	});

	my $db = "$locked/dmarc.db";
	my $reporter = $CLASS->new('db' => $db);
	my $history = history(record());
	with_revoked('create' => $locked, sub {
		throws_ok { $reporter->import_history($history) } qr/\ACannot open lock file \Q$db\E\.import\.lock: /,
			'no lock file can be made';
	});
	is($reporter->import_history($history), 1, 'nothing was lost: it imports afterwards');

	with_revoked('create' => $locked, sub {
		my ($program, $mail) = mailer();
		throws_ok { send_day($reporter, 'sendmail' => $program) } qr/\ACannot open lock file \Q$db\E\.send\.lock: /,
			'sending stops before any mail';
		is_deeply([ $mail->() ], [], 'and none went');
	});
	is(send_day($reporter, 'dry_run' => 1)->{'previews'}[0]{'message_count'}, 1, 'the message is still unreported');
};

# Strategy: the history file is in a directory that cannot be searched
subtest 'an unreachable history file' => sub {
	plan(skip_all => 'cannot revoke search permission here') unless(can_revoke_search($dir));
	my $private = new_path();
	mkdir($private) or die "mkdir: $!";
	my $history = write_to('>:raw', "$private/history.dat", record());
	my $reporter = $CLASS->new('db' => new_path('.db'));
	with_revoked('search' => $private, sub {
		throws_ok { $reporter->import_history($history) } qr/\ACannot open \Q$history\E: /, 'refused clearly';
	});
	is($reporter->import_history($history), 1, 'the same object then succeeds');
};

is_deeply(\@warnings, [], 'no unexpected warnings') or diag(@warnings);
done_testing();
