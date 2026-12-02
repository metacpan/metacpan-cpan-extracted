#!/usr/bin/env perl
#
# The rollup answers a question the per-IP rows cannot: how much of the corpus
# is one network, so that a decision to block a provider can rest on a number
# rather than on a tally of the rows above.  It is computed from the whois owner
# the rows already show, so the test puts a whois of its own on PATH and gives
# each address a fixed answer; nothing here reaches the network.

use strict;
use warnings;

use Test::Most;

use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use IO::Compress::Gzip qw(gzip $GzipError);
use IO::Compress::Zip qw(zip $ZipError);

# The stub is a shell script, and so is the timeout that runs it.
plan skip_all => 'whois is stubbed with shell scripts on PATH' if($^O eq 'MSWin32');

my $SCRIPT = File::Spec->catfile(dirname(File::Spec->rel2abs($0)), File::Spec->updir(), 'bin', 'dmarc-summary');
plan skip_all => "Cannot find $SCRIPT" unless(-r $SCRIPT);

my $TMP = tempdir(CLEANUP => 1);
my $STUBS = File::Spec->catdir($TMP, 'bin');
my $FAKE_HOME = File::Spec->catdir($TMP, 'home');
my $LOOKUPS = File::Spec->catfile($TMP, 'lookups.log');
# DMARC_EXPECTED for the runs that follow.
our $OURS = '';

# The window every report covers.  The staleness check reads the newest one it
# has seen, so the tests that are not about it use a window that has just
# ended, and the ones that are move it into the past.
our $PERIOD = {'begin' => time() - 86400, 'end' => time()};

sub slurp
{
	my $path = shift;

	local $/;
	open(my $fh, '<', $path) or return '';
	my $text = <$fh>;
	close($fh);

	return $text;
}

sub spew
{
	my ($path, $text, $mode) = @_;

	open(my $fh, '>', $path) or die "Cannot write $path: $!";
	print {$fh} $text;
	close($fh);

	chmod($mode, $path) if(defined($mode));

	return;
}

# A report with the records given, named and counted as the reporters count
# them.  Every record is unsigned, because that is what the forgeries in this
# corpus look like and it keeps the NOTE column out of the way of the rollup.
sub report_xml
{
	my (@records) = @_;

	my $begin = $PERIOD->{'begin'};
	my $end = $PERIOD->{'end'};

	my $body = join('', map {
		my $ip = $_->{'ip'};
		my $count = $_->{'count'} // 1;
		<<"RECORD";
  <record>
    <row>
      <source_ip>$ip</source_ip>
      <count>$count</count>
      <policy_evaluated>
        <disposition>quarantine</disposition>
        <dkim>fail</dkim>
        <spf>fail</spf>
      </policy_evaluated>
    </row>
    <identifiers>
      <header_from>example.org</header_from>
    </identifiers>
    <auth_results>
      <spf>
        <domain>example.org</domain>
        <result>softfail</result>
      </spf>
    </auth_results>
  </record>
RECORD
	} @records);

	return <<"REPORT";
<?xml version="1.0" encoding="UTF-8" ?>
<feedback>
  <version>1.0</version>
  <report_metadata>
    <org_name>reporter.example</org_name>
    <email>noreply\@reporter.example</email>
    <report_id>1234567890</report_id>
    <date_range>
      <begin>$begin</begin>
      <end>$end</end>
    </date_range>
  </report_metadata>
  <policy_published>
    <domain>example.org</domain>
    <adkim>r</adkim>
    <aspf>r</aspf>
    <p>quarantine</p>
    <sp>quarantine</sp>
    <pct>100</pct>
  </policy_published>
$body</feedback>
REPORT
}

# The whois the programme will find, answering from the registry fields the
# lookup reads.  One owner is deliberately longer than any column in the output,
# so that a name cut down to fit is caught rather than silently added to another
# owner with the same prefix.  Two of the addresses are the same provider as the
# registries actually spell it: one range answers with an OrgName and the other
# with only a NetName.
sub stub_whois
{
	make_path($STUBS);

	spew(File::Spec->catfile($STUBS, 'whois'), <<'WHOIS' . "echo \"\$1\" >> '$LOOKUPS'\n" . <<'ANSWERS', oct(755));
#!/bin/sh
WHOIS
case "$1" in
	192.0.2.1)
		echo 'OrgName:   DigitalOcean, LLC'
		;;
	192.0.2.2)
		echo 'NetName:   DIGITALOCEAN'
		;;
	192.0.2.3)
		echo 'org-name:  "Cloud Technologies" LLC trading as Cloud.ru'
		echo 'country:   RU'
		;;
	*)
		echo 'NetName:   NOTHING-1'
		;;
esac
ANSWERS

	# The lookup is wrapped in timeout, which macOS does not install, so the
	# stub stands in for it and the programme still runs whatever is on PATH.
	spew(File::Spec->catfile($STUBS, 'timeout'), <<'TIMEOUT', oct(755));
#!/bin/sh
shift
exec "$@"
TIMEOUT

	return;
}

# Run the programme as a programme: the rollup is written to standard output
# and nowhere else, so it has to be read from a real one.
sub run_script
{
	my (@args) = @_;

	my $out = File::Spec->catfile($TMP, 'stdout.txt');
	my $err = File::Spec->catfile($TMP, 'stderr.txt');

	local $ENV{'PATH'} = join(':', $STUBS, $ENV{'PATH'} // '');
	# Nothing of the developer's own: no reports, archive or addresses.
	local $ENV{'HOME'} = $FAKE_HOME;
	local $ENV{'DMARC_EXPECTED'} = $OURS;
	local $ENV{'DMARC_ARCHIVE_DIR'};
	delete($ENV{'DMARC_ARCHIVE_DIR'});

	my $pid = fork();
	die "fork: $!" unless(defined($pid));

	if(!$pid) {
		open(STDOUT, '>', $out) or exit 127;
		open(STDERR, '>', $err) or exit 127;
		exec($^X, $SCRIPT, @args) or exit 127;
	}

	waitpid($pid, 0);

	return ($? >> 8, slurp($out), slurp($err));
}

stub_whois();

# Two reports, ten messages between them, eight of them from two addresses of
# one network: the rollup has to add the addresses together, which is the whole
# point of it.
my $first = File::Spec->catfile($TMP, 'first.xml');
my $second = File::Spec->catfile($TMP, 'second.xml');

spew($first, report_xml({'ip' => '192.0.2.1', 'count' => 5}));
spew($second, report_xml({'ip' => '192.0.2.2', 'count' => 3}, {'ip' => '192.0.2.3', 'count' => 2}));

subtest 'the rollup totals the corpus by owner' => sub {
	my ($status, $out, $err) = run_script($first, $second);

	is($status, 0, 'it exits 0') or diag($err);
	like($out, qr/\bTOTAL: 2 files, 10 messages\b/, 'the grand total is unchanged');

	like($out, qr/^\tOWNER\s+MESSAGES\s+SHARE$/m, 'the rollup is headed by owner, messages and share');

	like($out, qr/^\tDigitalOcean, LLC\s+8\s+80\.0%$/m,
		'both addresses of one owner are one line, with the share of the corpus');

	like($out, qr/^\t"Cloud Technologies" LLC trading as Cloud\.ru\s+2\s+20\.0%$/m,
		'a long owner name is not cut down to the column width');
};

subtest 'one provider is one line however the registry spells it' => sub {
	my ($status, $out, $err) = run_script($first, $second);

	is($status, 0, 'it exits 0') or diag($err);

	my @lines = $out =~ /^\t(DigitalOcean, LLC|DIGITALOCEAN)\s+\d+\s+\d+\.\d%$/mg;
	is_deeply(\@lines, ['DigitalOcean, LLC'],
		'the OrgName and the NetName spelling are one line, under the fuller name')
		or diag($out);

	like($out, qr/^\tDigitalOcean, LLC\s+8\s+80\.0%$/m,
		'and the messages of both addresses are in it');
};

subtest 'the biggest owner comes first' => sub {
	my ($status, $out, $err) = run_script($first, $second);

	is($status, 0, 'it exits 0') or diag($err);

	my ($do) = $out =~ /^\t(DigitalOcean, LLC)\s/m;

	is($do, 'DigitalOcean, LLC', 'the busiest owner is in the rollup');
	ok(index($out, 'DigitalOcean, LLC') < index($out, '"Cloud Technologies" LLC'),
		'and it is listed above the smaller one');
};

subtest 'one report is summarised without a rollup' => sub {
	my ($status, $out, $err) = run_script($first);

	is($status, 0, 'it exits 0') or diag($err);
	unlike($out, qr/\bSHARE\b/, 'there is nothing to total by owner against');
	unlike($out, qr/\bTOTAL:/, 'and no grand total either');
	like($out, qr/192\.0\.2\.1\s+5/, 'the per-IP row is still there') or diag($out);
};

subtest 'the rollup uses the names the rows show' => sub {
	my ($status, $out, $err) = run_script($first, $second);

	is($status, 0, 'it exits 0') or diag($err);

	my %owners = map { $_ => 1 } $out =~ /^\t(\S.*?)\s{2,}\d+\s+\d+\.\d%$/mg;
	ok($owners{'DigitalOcean, LLC'}, 'the owner is named as whois gives it')
		or diag($out);
};

# The OURS column is what separates our own failures from somebody else's
# forgeries, and which addresses are ours is for the caller to say.
subtest 'our addresses come from DMARC_EXPECTED and --ours' => sub {
	my $third = File::Spec->catfile($TMP, 'third.xml');
	spew($third, report_xml({'ip' => '198.51.100.1', 'count' => 1},
		{'ip' => '198.51.100.2', 'count' => 2}, {'ip' => '192.0.2.1'}));

	local $OURS = '198.51.100.1';
	my ($status, $out, $err) = run_script('--ours=198.51.100.2', $third);

	is($status, 0, 'it exits 0') or diag($err);
	like($out, qr/^\t198\.51\.100\.1\s+1\s+fail\s+fail\s+quarantine\s+yes\s/m, 'one from the environment');
	like($out, qr/^\t198\.51\.100\.2\s+2\s+fail\s+fail\s+quarantine\s+yes\s/m, 'one from the option');
	like($out, qr/^\t192\.0\.2\.1\s+1\s+fail\s+fail\s+quarantine\s+no\s/m, 'and nobody else');
	like($out, qr/\b4 messages, 3 from our IPs\b/, 'the count of our messages includes both');

	local $OURS = '';
	($status, $out) = run_script($third);
	like($out, qr/\b4 messages, 0 from our IPs\b/, 'no address is ours unless somebody says so');
};

# Silence is the failure that does not look like one: a corpus that stopped
# growing is a directory that still summarises cleanly, so the newest window is
# the only evidence the programme has that reports are still being sent.
subtest 'a corpus that has stopped moving is called out' => sub {
	local $PERIOD = {'begin' => time() - 6 * 86400, 'end' => time() - 5 * 86400};
	my $stale = File::Spec->catfile($TMP, 'stale.xml');
	spew($stale, report_xml({'ip' => '192.0.2.1', 'count' => 2}));

	my ($status, $out, $err) = run_script($stale);

	is($status, 0, 'the reports that were read were still summarised') or diag($err);
	like($err, qr/newest report period ends .*5 days ago/, 'the age of the newest window is given')
		or diag($err);
	like($err, qr/DMARC reporting may have stopped/, 'and it says what that means');
	like($out, qr/192\.0\.2\.1\s+2/, 'the summary is printed as usual') or diag($out);
};

subtest 'a corpus that is up to date is not called out' => sub {
	local $PERIOD = {'begin' => time() - 3600, 'end' => time() - 600};
	my $fresh = File::Spec->catfile($TMP, 'fresh.xml');
	spew($fresh, report_xml({'ip' => '192.0.2.1'}));

	my ($status, $out, $err) = run_script($fresh);

	is($status, 0, 'it exits 0') or diag($err);
	unlike($err, qr/DMARC reporting may have stopped/, 'a current corpus is silent') or diag($err);
};

subtest '--max-age moves the threshold' => sub {
	local $PERIOD = {'begin' => time() - 6 * 86400, 'end' => time() - 5 * 86400};
	my $stale = File::Spec->catfile($TMP, 'stale-age.xml');
	spew($stale, report_xml({'ip' => '192.0.2.1'}));

	my ($status, $out, $err) = run_script('--max-age=7', $stale);

	is($status, 0, 'it exits 0') or diag($err);
	unlike($err, qr/DMARC reporting may have stopped/, 'a week of tolerance accepts five days')
		or diag($err);

	($status, $out, $err) = run_script('--max-age=4', $stale);

	is($status, 0, 'it still exits 0') or diag($err);
	like($err, qr/\(--max-age=4\)/, 'and four days warns, naming the threshold') or diag($err);
};

subtest '--no-whois asks whois nothing' => sub {
	unlink($LOOKUPS);
	run_script($first);
	ok(-e $LOOKUPS, 'whois is asked by default');

	unlink($LOOKUPS);
	my ($status, $out, $err) = run_script('--no-whois', $first);
	is($status, 0, 'it exits 0') or diag($err);
	ok(!-e $LOOKUPS, 'and not at all with --no-whois');
};

subtest 'gzipped and zipped reports are read, oversized ones are not' => sub {
	my $plain = File::Spec->catfile($TMP, 'to-pack.xml');
	spew($plain, report_xml({'ip' => '192.0.2.1', 'count' => 7}));

	my $gz = File::Spec->catfile($TMP, 'packed.xml.gz');
	gzip($plain => $gz) or die "gzip: $GzipError";
	my $zip = File::Spec->catfile($TMP, 'packed.zip');
	zip($plain => $zip, 'Name' => 'report.xml') or die "zip: $ZipError";

	foreach my $file ($gz, $zip) {
		my ($status, $out, $err) = run_script($file);
		like($out, qr/192\.0\.2\.1\s+7/, "$file is read") or diag($err);
	}

	my $huge = File::Spec->catfile($TMP, 'huge.xml');
	spew($huge, '<feedback>');
	truncate($huge, 11 * 1024 * 1024) or die "truncate: $!";
	my $bomb = File::Spec->catfile($TMP, 'bomb.xml.gz');
	my $big = '<feedback>' . (' ' x (21 * 1024 * 1024));
	gzip(\$big => $bomb) or die "gzip: $GzipError";

	my (undef, undef, $err) = run_script($huge, $bomb);
	like($err, qr/Skipping \Q$huge\E: too large/, 'a file too large to be a report');
	like($err, qr/Skipping \Q$bomb\E: expands too far/, 'and one that expands too far');
};

subtest 'control characters in a report do not reach the output' => sub {
	my $odd = File::Spec->catfile($TMP, 'odd.xml');
	(my $xml = report_xml({'ip' => '192.0.2.1'})) =~ s/reporter\.example</rep\x1b[2Jorter</;
	spew($odd, $xml);

	my ($status, $out) = run_script($odd);
	is($status, 0, 'it exits 0');
	unlike($out, qr/\x1b/, 'no escape character is printed');
	like($out, qr/rep \[2Jorter/, 'it is a space');
};

subtest 'a run over the default places looks in the archive before warning' => sub {
	my $downloads = File::Spec->catdir($FAKE_HOME, 'Downloads');
	my $archive = File::Spec->catdir($FAKE_HOME, 'dmarc-archive');
	make_path($downloads, $archive);
	local $PERIOD = {'begin' => time() - 6 * 86400, 'end' => time() - 5 * 86400};
	spew(File::Spec->catfile($archive, 'old.xml'), report_xml({'ip' => '192.0.2.1'}));

	my ($status, undef, $err) = run_script();
	is($status, 2, 'there is nothing to summarise');
	like($err, qr/DMARC reporting may have stopped/, 'and the archive shows reporting has stopped');

	{
		local $PERIOD = {'begin' => time() - 3600, 'end' => time()};
		spew(File::Spec->catfile($archive, 'new.xml'), report_xml({'ip' => '192.0.2.1'}));
	}
	(undef, undef, $err) = run_script();
	unlike($err, qr/may have stopped/, 'a current archive is silent');

	spew(File::Spec->catfile($downloads, 'old.xml'), report_xml({'ip' => '192.0.2.1'}));
	(undef, undef, $err) = run_script();
	unlike($err, qr/may have stopped/, 'even when an old report is still in Downloads');
};

subtest '--help' => sub {
	my ($status, $out) = run_script('--help');
	is($status, 0, 'exits 0');
	like($out, qr/--no-whois/, 'and lists the options');
};

done_testing();
