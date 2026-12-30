use strict;
use warnings;

use Test::More;
use File::Temp qw(tempdir);
use DBI;
use IO::Uncompress::Gunzip qw(gunzip $GunzipError);
use MIME::Base64 qw(decode_base64);
use Time::Local qw(timegm);
use lib 'lib', 't/lib';
use CleanEnv;

use FakeSendmail qw(fake_sendmail);

use Mail::DMARC::Reporter;

sub history_record
{
	my %p = @_;

	my %default = (
		'job' => 'job1',
		'reporter' => 'mail.example.org',
		'received' => 1000,
		'ip' => '192.0.2.10',
		'from' => 'example.org',
		'mfrom' => 'example.org',
		'spf' => 0,
		'dkim' => [ ['example.org', 'sel1', 0] ],
		'pdomain' => 'example.org',
		'policy' => 16,
		'rua' => ['mailto:dmarc@example.org!10m', 'mailto:abuse@example.org'],
		'pct' => 100,
		'adkim' => 114,
		'aspf' => 114,
		'p' => 113,
		'sp' => 113,
		'align_dkim' => 4,
		'align_spf' => 4,
		'arc' => 0,
		'arc_policy' => '0 json:[]',
		'action' => 2,
	);
	my %value = (%default, %p);

	my @lines = (
		"job $value{'job'}",
		"reporter $value{'reporter'}",
		"received $value{'received'}",
		"ipaddr $value{'ip'}",
		"from $value{'from'}",
		"mfrom $value{'mfrom'}",
		"spf $value{'spf'}",
	);
	foreach my $signature (@{$value{'dkim'}}) {
		push @lines, "dkim $signature->[0] $signature->[1] $signature->[2]";
	}
	push @lines, (
		"pdomain $value{'pdomain'}",
		"policy $value{'policy'}",
	);
	foreach my $rua (@{$value{'rua'}}) {
		push @lines, "rua $rua";
	}
	push @lines, (
		"pct $value{'pct'}",
		"adkim $value{'adkim'}",
		"aspf $value{'aspf'}",
		"p $value{'p'}",
		"sp $value{'sp'}",
		"align_dkim $value{'align_dkim'}",
		"align_spf $value{'align_spf'}",
		"arc $value{'arc'}",
		"arc_policy $value{'arc_policy'}",
		"action $value{'action'}",
	);

	return join('', map { "$_\n" } @lines);
}

sub messages_in
{
	my $path = shift;

	return () unless(-s $path);
	open(my $fh, '<', $path) or die "Cannot read $path: $!";
	local $/;
	my $text = <$fh>;
	close($fh);

	return ($text =~ /^===MESSAGE===\n(.*?)(?=^===MESSAGE===\n|\z)/msg);
}

sub message_count
{
	my $path = shift;

	my @messages = messages_in($path);
	return scalar(@messages);
}

sub attachment_xml
{
	my $mail = shift;

	my ($base64) = $mail =~ /Content-Type: application\/gzip[^\n]*\nContent-Disposition:[^\n]*\nContent-Transfer-Encoding: base64\n\n(.*?)\n--/s;
	return undef unless(defined($base64));
	my $gzip = decode_base64($base64);
	my $xml;
	gunzip(\$gzip => \$xml) or return undef;

	return $xml;
}

my $dir = tempdir(CLEANUP => 1);
my $db = "$dir/dmarc.sqlite";
my $history = "$dir/history.dat";
my $out = "$dir/sent.messages";
my $fake = fake_sendmail("$dir/sendmail", <<'SCRIPT');
use strict;
use warnings;
my $out = $ENV{'FAKE_SENDMAIL_OUT'} or die "FAKE_SENDMAIL_OUT unset\n";
local $/;
my $message = <STDIN>;
exit(1) if($ENV{'FAKE_SENDMAIL_FAIL'});
open(my $fh, '>>', $out) or die "Cannot write $out: $!\n";
print {$fh} "===MESSAGE===\n", $message;
close($fh);
exit(0);
SCRIPT

local $ENV{'FAKE_SENDMAIL_OUT'} = $out;
delete $ENV{'FAKE_SENDMAIL_FAIL'};

my $begin = timegm(0, 0, 0, 28, 11, 2026);
my $end = $begin + 86400;
my $reporter = Mail::DMARC::Reporter->new(db => $db);

open(my $fh, '>', $history) or die "Cannot write $history: $!";
print {$fh}
	history_record(
		job => 'legit1', received => $begin + 100, ip => '192.0.2.10',
		from => 'example.org', mfrom => 'example.org', spf => 0,
		dkim => [ ['example.org', 'sel1', 0] ],
		align_dkim => 4, align_spf => 4, action => 2,
	),
	history_record(
		job => 'spoof1', received => $begin + 200, ip => '198.51.100.5',
		from => 'example.org', mfrom => 'evil.example', spf => 7,
		dkim => [ ['evil.example', 'bad', 7] ],
		align_dkim => 5, align_spf => 5, action => 4,
	),
	history_record(
		job => 'spoof2', received => $begin + 300, ip => '198.51.100.5',
		from => 'example.org', mfrom => 'evil.example', spf => 7,
		dkim => [ ['evil.example', 'bad', 7] ],
		align_dkim => 5, align_spf => 5, action => 4,
	),
	history_record(
		job => 'v6-1', received => $begin + 350, ip => '2001:db8::1',
		from => 'example.org', mfrom => 'example.org', spf => 0,
		dkim => [ ['example.org', 'sel1', 0] ],
		align_dkim => 4, align_spf => 4, action => 2,
	),
	history_record(
		job => 'skip1', received => $begin + 400, ip => '203.0.113.9',
		from => 'example.net', mfrom => 'example.net', pdomain => 'example.net',
		rua => ['-'], p => 110, sp => 110, adkim => 115, aspf => 115,
		dkim => [ ['example.net', 's', 0] ],
		align_dkim => 4, align_spf => 4, action => 2,
	);
close($fh);
is($reporter->import_history($history), 5, 'five messages imported');

my $result = $reporter->send_reports(
	'date' => '2026-12-28',
	'org_name' => 'Example Receiver',
	'email' => 'dmarc@receiver.example',
	'from' => 'dmarc-noreply@receiver.example',
	'sendmail' => $fake,
);

is(scalar(@{$result->{'sent'}}), 1, 'one report sent');
is(scalar(@{$result->{'failed'}}), 0, 'no send failure');
is(scalar(@{$result->{'skipped'}}), 1, 'one domain skipped');
is($result->{'skipped'}[0]{'domain'}, 'example.net', 'the domain without rua was skipped');
my $sent = $result->{'sent'}[0];
is($sent->{'domain'}, 'example.org', 'the report is for example.org');
is($sent->{'recipients'}, 'dmarc@example.org, abuse@example.org', 'rua addresses are used, size suffix stripped');
is($sent->{'message_count'}, 4, 'four messages are in the report');

my @messages = messages_in($out);
is(scalar(@messages), 2, 'sendmail received one message per recipient');
my ($mail) = grep { /^To: dmarc\@example\.org$/m } @messages;
ok(defined($mail), 'one message is addressed to the first recipient');
is(scalar(grep { /^To: abuse\@example\.org$/m } @messages), 1, 'one message is addressed to the second recipient');
like($mail, qr/\AFrom: dmarc-noreply\@receiver\.example\n/, 'From header is the configured sender');
like($mail, qr/^To: dmarc\@example\.org$/m, 'To header has one recipient');
like($mail, qr/^Subject: Report Domain: example\.org Submitter: receiver\.example Report-ID: <\S+\@receiver\.example>$/m, 'Subject has the report fields');
like($mail, qr/^Auto-Submitted: auto-generated$/m, 'message is marked auto-generated');
like($mail, qr/^Content-Type: application\/gzip; name="receiver\.example!example\.org!$begin!$end\.xml\.gz"$/m, 'attachment has the expected name');

my $xml = attachment_xml($mail);
ok(defined($xml), 'gzip attachment can be read as XML');
like($xml, qr/<feedback>\s*<version>1\.0<\/version>\s*<report_metadata>/, 'report has the RFC 7489 version element');
like($xml, qr/<org_name>Example Receiver<\/org_name>/, 'organization name is in the report');
like($xml, qr/<email>dmarc\@receiver\.example<\/email>/, 'reporting email is in the report');
like($xml, qr/<report_id>\S+<\/report_id>/, 'report ID is present');
like($xml, qr/<begin>$begin<\/begin>/, 'report period starts at the day boundary');
like($xml, qr/<end>$end<\/end>/, 'report period ends at the next day boundary');
like($xml, qr/<domain>example\.org<\/domain>\s*<adkim>r<\/adkim>\s*<aspf>r<\/aspf>\s*<p>quarantine<\/p>\s*<sp>quarantine<\/sp>\s*<pct>100<\/pct>\s*<fo>0<\/fo>/, 'published policy is in the report');

my @records = ($xml =~ /<record>/g);
is(scalar(@records), 3, 'three grouped records are in the report');
like($xml, qr{<source_ip>198\.51\.100\.5</source_ip>\s*<count>2</count>\s*<policy_evaluated>\s*<disposition>quarantine</disposition>\s*<dkim>fail</dkim>\s*<spf>fail</spf>\s*</policy_evaluated>\s*</row>\s*<identifiers>\s*<envelope_from>evil\.example</envelope_from>\s*<header_from>example\.org</header_from>}, 'spoofed messages are grouped with count 2');
like($xml, qr/<domain>evil\.example<\/domain>\s*<selector>bad<\/selector>\s*<result>fail<\/result>/, 'failed DKIM signature is recorded');
like($xml, qr{<spf>\s*<domain>evil\.example</domain>\s*<scope>mfrom</scope>\s*<result>fail</result>\s*</spf>}, 'failed SPF result is recorded with its scope');
like($xml, qr{<source_ip>192\.0\.2\.10</source_ip>\s*<count>1</count>\s*<policy_evaluated>\s*<disposition>none</disposition>\s*<dkim>pass</dkim>\s*<spf>pass</spf>}, 'the accepted message has pass alignment and disposition none');
like($xml, qr/<domain>example\.org<\/domain>\s*<selector>sel1<\/selector>\s*<result>pass<\/result>/, 'passing DKIM signature is recorded');
like($xml, qr{<spf>\s*<domain>example\.org</domain>\s*<scope>mfrom</scope>\s*<result>pass</result>\s*</spf>}, 'passing SPF result is recorded with its scope');
like($xml, qr{<identifiers>\s*<envelope_from>example\.org</envelope_from>\s*<header_from>example\.org</header_from>\s*</identifiers>}, 'envelope_from is present for the accepted message');
like($xml, qr{<source_ip>2001:0db8:0000:0000:0000:0000:0000:0001</source_ip>\s*<count>1</count>}, 'compressed IPv6 source address is expanded to eight groups');
unlike($xml, qr/example\.net/, 'the skipped domain is not in the report');

my $dbh = DBI->connect("dbi:SQLite:dbname=$db", '', '', { 'RaiseError' => 1 });
is($dbh->selectrow_array("SELECT status FROM reports WHERE domain = 'example.org'"), 'sent', 'sent report has status sent');
is($dbh->selectrow_array("SELECT status FROM reports WHERE domain = 'example.net'"), 'skipped', 'skipped domain is recorded');
is($dbh->selectrow_array('SELECT COUNT(*) FROM reports'), 2, 'two report rows exist');
is($dbh->selectrow_array('SELECT COUNT(*) FROM report_messages'), 5, 'all five messages are assigned to reports');

# Running the same day again must not send or store anything again.
my $again = $reporter->send_reports(
	'date' => '2026-12-28', 'org_name' => 'Example Receiver',
	'email' => 'dmarc@receiver.example', 'from' => 'dmarc-noreply@receiver.example',
	'sendmail' => $fake,
);
is(scalar(@{$again->{'sent'}}), 0, 'no report is sent again');
is(message_count($out), 2, 'sendmail still has only the original messages');
is($dbh->selectrow_array('SELECT COUNT(*) FROM reports'), 2, 'no new report row was added');

# Dry run of the next day changes nothing and returns the XML.
open($fh, '>>', $history) or die "Cannot append $history: $!";
print {$fh} history_record(
	job => 'next1', received => $end + 10, ip => '192.0.2.11',
	from => 'example.org', mfrom => 'example.org', spf => 0,
	dkim => [ ['example.org', 'sel1', 0] ],
	align_dkim => 4, align_spf => 4, action => 2,
);
close($fh);
is($reporter->import_history($history), 1, 'next-day message imported');

my $dry = $reporter->send_reports(
	'date' => '2026-12-29', 'org_name' => 'Example Receiver',
	'email' => 'dmarc@receiver.example', 'from' => 'dmarc-noreply@receiver.example',
	'sendmail' => $fake, 'dry_run' => 1,
);
is(scalar(@{$dry->{'previews'}}), 1, 'dry run returns one preview');
is($dry->{'previews'}[0]{'domain'}, 'example.org', 'preview is for example.org');
like($dry->{'previews'}[0]{'xml'}, qr/<source_ip>192\.0\.2\.11<\/source_ip>/, 'preview XML has the new message');
is(scalar(@{$dry->{'sent'}}), 0, 'dry run sends nothing');
is(message_count($out), 2, 'dry run does not call sendmail');
is($dbh->selectrow_array('SELECT COUNT(*) FROM reports'), 2, 'dry run writes no report row');

my $next_day = $reporter->send_reports(
	'date' => '2026-12-29', 'org_name' => 'Example Receiver',
	'email' => 'dmarc@receiver.example', 'from' => 'dmarc-noreply@receiver.example',
	'sendmail' => $fake,
);
is(scalar(@{$next_day->{'sent'}}), 1, 'next-day report is sent');
is(message_count($out), 4, 'sendmail has the next-day messages too');
is($dbh->selectrow_array('SELECT COUNT(*) FROM reports'), 3, 'next-day report row exists');

# A failed send is kept and retried without making a second report.
open($fh, '>>', $history) or die "Cannot append $history: $!";
print {$fh} history_record(
	job => 'retry1', received => $end + 86400 + 10, ip => '192.0.2.12',
		from => 'retry.example', mfrom => 'retry.example', pdomain => 'retry.example',
		spf => 0, rua => ['mailto:dmarc@retry.example'], p => 110, sp => 110,
	dkim => [ ['retry.example', 'r', 0] ],
	align_dkim => 4, align_spf => 4, action => 2,
);
close($fh);
is($reporter->import_history($history), 1, 'retry-domain message imported');

$ENV{'FAKE_SENDMAIL_FAIL'} = 1;
my $failed = $reporter->send_reports(
	'date' => '2026-12-30', 'org_name' => 'Example Receiver',
	'email' => 'dmarc@receiver.example', 'from' => 'dmarc-noreply@receiver.example',
	'sendmail' => $fake,
);
is(scalar(@{$failed->{'failed'}}), 1, 'failed send is reported');
is(scalar(@{$failed->{'sent'}}), 0, 'nothing was sent');
is($dbh->selectrow_array("SELECT status FROM reports WHERE domain = 'retry.example'"), 'failed', 'failed report is stored as failed');
my $failed_id = $failed->{'failed'}[0]{'report_id'};
ok(defined($failed_id) && length($failed_id), 'failed report has an ID');
is($dbh->selectrow_array('SELECT COUNT(*) FROM reports'), 4, 'one report row for the failed send');
is(message_count($out), 4, 'nothing reached the sendmail output');

delete $ENV{'FAKE_SENDMAIL_FAIL'};
my $retried = $reporter->send_reports(
	'date' => '2026-12-30', 'org_name' => 'Example Receiver',
	'email' => 'dmarc@receiver.example', 'from' => 'dmarc-noreply@receiver.example',
	'sendmail' => $fake,
);
is(scalar(@{$retried->{'failed'}}), 0, 'retry succeeds');
is(scalar(@{$retried->{'sent'}}), 1, 'the failed report is retried and sent');
is($retried->{'sent'}[0]{'report_id'}, $failed_id, 'the retried report keeps the same report ID');
is($dbh->selectrow_array("SELECT status FROM reports WHERE domain = 'retry.example'"), 'sent', 'retried report is now sent');
is($dbh->selectrow_array('SELECT COUNT(*) FROM reports'), 4, 'retry did not make a second report row');
my @retried_messages = messages_in($out);
is(scalar(@retried_messages), 5, 'the retried report reached sendmail once');
like($retried_messages[-1], qr/^Subject: Report Domain: retry\.example /m, 'the sent message is for retry.example');
is($dbh->selectrow_array('SELECT COUNT(*) FROM report_messages'), 7, 'seven messages are assigned to reports');

# A rua size limit controls which recipients get the report.
my $limit_db = "$dir/limits.sqlite";
my $limit_history = "$dir/limits.dat";
my $limit_out = "$dir/limits.messages";
$ENV{'FAKE_SENDMAIL_OUT'} = $limit_out;
my $limit_reporter = Mail::DMARC::Reporter->new(db => $limit_db);
my $limit_begin = timegm(0, 0, 0, 29, 11, 2026);
open(my $lfh, '>', $limit_history) or die "Cannot write $limit_history: $!";
print {$lfh}
	history_record(
		job => 'partial1', received => $limit_begin + 100, ip => '192.0.2.20',
		from => 'partial.example', mfrom => 'partial.example', pdomain => 'partial.example',
		spf => 0,
		rua => ['mailto:small@partial.example!1k', 'mailto:ok@partial.example!10m'],
		dkim => [ ['partial.example', 's', 0] ],
		align_dkim => 4, align_spf => 4, action => 2,
	),
	history_record(
		job => 'blocked1', received => $limit_begin + 200, ip => '192.0.2.21',
		from => 'blocked.example', mfrom => 'blocked.example', pdomain => 'blocked.example',
		spf => 0,
		rua => ['mailto:small@blocked.example!1'],
		dkim => [ ['blocked.example', 's', 0] ],
		align_dkim => 4, align_spf => 4, action => 2,
	);
close($lfh);
is($limit_reporter->import_history($limit_history), 2, 'two limit-test messages imported');
my $limited = $limit_reporter->send_reports(
	'date' => '2026-12-29', 'org_name' => 'Example Receiver',
	'email' => 'dmarc@receiver.example', 'from' => 'dmarc-noreply@receiver.example',
	'sendmail' => $fake,
);
is(scalar(@{$limited->{'sent'}}), 1, 'one report sent within the rua limit');
is($limited->{'sent'}[0]{'domain'}, 'partial.example', 'the fitting domain is sent');
is($limited->{'sent'}[0]{'recipients'}, 'ok@partial.example', 'recipient over the size limit is not used');
is(scalar(@{$limited->{'skipped'}}), 1, 'one domain skipped for its size limits');
is($limited->{'skipped'}[0]{'domain'}, 'blocked.example', 'the blocked domain is skipped');
like($limited->{'skipped'}[0]{'reason'}, qr/size limit/i, 'the skip reason names the size limit');
my @limited_messages = messages_in($limit_out);
is(scalar(@limited_messages), 1, 'the limited report reached sendmail once');
like($limited_messages[0], qr/^To: ok\@partial\.example$/m, 'To header has only the fitting recipient');
unlike($limited_messages[0], qr/small\@partial\.example/, 'the too-small recipient is not in the message');
my $limit_dbh = DBI->connect("dbi:SQLite:dbname=$limit_db", '', '', { 'RaiseError' => 1 });
is($limit_dbh->selectrow_array("SELECT status FROM reports WHERE domain = 'partial.example'"), 'sent', 'the fitting report has status sent');
is($limit_dbh->selectrow_array("SELECT status FROM reports WHERE domain = 'blocked.example'"), 'skipped', 'the blocked report has status skipped');
is($limit_dbh->selectrow_array('SELECT COUNT(*) FROM report_messages'), 2, 'the limit-test messages are assigned to reports');

# A report belongs to the policy domain, not the From: subdomain.
my $sub_db = "$dir/subdomain.sqlite";
my $sub_history = "$dir/subdomain.dat";
my $sub_out = "$dir/subdomain.messages";
$ENV{'FAKE_SENDMAIL_OUT'} = $sub_out;
my $sub_reporter = Mail::DMARC::Reporter->new(db => $sub_db);
my $sub_begin = timegm(0, 0, 0, 30, 11, 2026);
my $sub_end = $sub_begin + 86400;
open(my $sub_fh, '>', $sub_history) or die "Cannot write $sub_history: $!";
print {$sub_fh}
history_record(
	job => 'sub1', received => $sub_begin + 10, ip => '192.0.2.30',
	from => 'news.example.com', mfrom => 'news.example.com',
	pdomain => 'example.com', rua => ['mailto:dmarc@example.com'],
	dkim => [ ['example.com', 's', 0] ],
	align_dkim => 4, align_spf => 4, action => 2,
),
history_record(
	job => 'sub2', received => $sub_begin + 20, ip => '192.0.2.31',
	from => 'example.com', mfrom => 'example.com',
	pdomain => 'example.com', rua => ['mailto:dmarc@example.com'],
	dkim => [ ['example.com', 's', 0] ],
	align_dkim => 4, align_spf => 4, action => 2,
),
history_record(
	job => 'fallback1', received => $sub_begin + 30, ip => '192.0.2.32',
	from => 'fallback.example', mfrom => 'fallback.example',
	pdomain => '-', rua => ['mailto:dmarc@fallback.example'],
	dkim => [ ['fallback.example', 's', 0] ],
	align_dkim => 4, align_spf => 4, action => 2,
);
close($sub_fh);
is($sub_reporter->import_history($sub_history), 3, 'subdomain messages imported');
my $sub_result = $sub_reporter->send_reports(
	'date' => '2026-12-30', 'org_name' => 'Example Receiver',
'email' => 'dmarc@receiver.example', 'from' => 'dmarc-noreply@receiver.example',
'sendmail' => $fake,
);
is(scalar(@{$sub_result->{'sent'}}), 2, 'two policy-domain reports sent');
my ($sub_sent) = grep { $_->{'domain'} eq 'example.com' } @{$sub_result->{'sent'}};
ok(defined($sub_sent), 'one report uses the policy domain');
is($sub_sent->{'message_count'}, 2, 'both messages for the policy domain are in the report');
my @sub_messages = messages_in($sub_out);
my ($sub_mail) = grep { /^To: dmarc\@example\.com$/m } @sub_messages;
ok(defined($sub_mail), 'the policy-domain report was sent');
like($sub_mail, qr/^Subject: Report Domain: example\.com /m, 'Subject uses the policy domain');
like($sub_mail, qr/^Content-Type: application\/gzip; name="receiver\.example!example\.com!$sub_begin!$sub_end\.xml\.gz"$/m, 'attachment name uses the policy domain');
my $sub_xml = attachment_xml($sub_mail);
like($sub_xml, qr/<domain>example\.com<\/domain>\s*<adkim>/, 'policy_published uses the policy domain');
like($sub_xml, qr/<header_from>news\.example\.com<\/header_from>/, 'the subdomain is kept in the record');
like($sub_xml, qr/<header_from>example\.com<\/header_from>/, 'messages from the policy domain share the report');
my $sub_dbh = DBI->connect("dbi:SQLite:dbname=$sub_db", '', '', { 'RaiseError' => 1 });
is($sub_dbh->selectrow_array('SELECT COUNT(*) FROM reports WHERE domain = ?', undef, 'example.com'), 1, 'the policy-domain report row is stored');
is($sub_dbh->selectrow_array('SELECT COUNT(*) FROM reports WHERE domain = ?', undef, 'news.example.com'), 0, 'no report row uses the subdomain');
is($sub_dbh->selectrow_array('SELECT COUNT(*) FROM reports WHERE domain = ?', undef, 'fallback.example'), 1, 'a missing pdomain falls back to the From: domain');

# Each recipient is checked against its own sized report email.
my $size_report = {
'domain' => 'example.org', 'report_id' => 'size-check', 'filename' => 'receiver.example!example.org!1!2.xml.gz',
'email' => 'dmarc@receiver.example', 'from_addr' => 'dmarc-noreply@receiver.example',
'content' => 'AAAA', 'period_begin' => 1, 'period_end' => 2,
};
my $first_size = length(Mail::DMARC::Reporter::_build_message($size_report, ['a@example.org']));
my $second_size = length(Mail::DMARC::Reporter::_build_message($size_report, ['b@example.org']));
my @size_targets = (
{ 'address' => 'a@example.org', 'limit' => $first_size },
{ 'address' => 'b@example.org', 'limit' => $second_size },
);
my @size_fit = Mail::DMARC::Reporter::_fit_rua_recipients($size_report, \@size_targets);
is(scalar(@size_fit), 2, 'recipients that fit when sent to each address are kept');

eval {
	$reporter->send_reports(
		'date' => '2026-02-30', 'org_name' => 'Example Receiver',
		'email' => 'dmarc@receiver.example', 'sendmail' => $fake,
	);
};
like($@, qr/Invalid date/, 'an impossible date is refused');

# A mailto address is kept when another kind of URI follows it in the list.
is_deeply(
	[ map { $_->{'address'} } Mail::DMARC::Reporter::_rua_recipients(
		'mailto:a@example.org,https://example.org/report, mailto:b@example.org'
	) ],
	[ 'a@example.org', 'b@example.org' ],
	'non-mailto URIs in a rua list are ignored without losing the others',
);

# The command line gives bytes, which must not be encoded to UTF-8 twice.
my $utf8_db = "$dir/utf8.sqlite";
my $utf8_history = "$dir/utf8.dat";
my $utf8_out = "$dir/utf8.messages";
$ENV{'FAKE_SENDMAIL_OUT'} = $utf8_out;
open(my $ufh, '>', $utf8_history) or die "Cannot write $utf8_history: $!";
print {$ufh} history_record(job => 'utf8', received => $begin + 100);
close($ufh);
Mail::DMARC::Reporter->new(db => $utf8_db)->import_history($utf8_history);

my $org_bytes = "Soci\xc3\xa9t\xc3\xa9";
my @command = (
	$^X, '-Ilib', 'bin/dmarc-send-reports', '--db', $utf8_db,
	'--org-name', $org_bytes, '--email', 'dmarc@receiver.example',
	'--date', '2026-12-28', '--sendmail', $fake,
);
open(my $pipe, '-|', @command, '--dry-run') or die "Cannot run @command: $!";
my $preview = do { local $/; <$pipe> };
ok(close($pipe), 'dry run with a non-ASCII organization name succeeds');
like($preview, qr/<org_name>\Q$org_bytes\E<\/org_name>/, 'dry run prints UTF-8');

open($pipe, '-|', @command) or die "Cannot run @command: $!";
my $sent_output = do { local $/; <$pipe> };
ok(close($pipe), 'report with a non-ASCII organization name is sent');
my ($utf8_mail) = messages_in($utf8_out);
like(attachment_xml($utf8_mail), qr/<org_name>\Q$org_bytes\E<\/org_name>/, 'the attachment is encoded once');

done_testing();
