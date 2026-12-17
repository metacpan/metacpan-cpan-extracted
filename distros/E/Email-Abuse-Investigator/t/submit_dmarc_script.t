#!/usr/bin/env perl
# t/submit_dmarc_script.t -- black-box tests for bin/submit_dmarc_report
#
# The programme looks up WHOIS owners and sends mail, so the tests replace the
# one lookup method in a small runner and put a stub SMTP server on the
# loopback address.  No test touches the network.

use strict;
use warnings;

use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempdir);
use IO::Select;
use IO::Socket::INET;
use Test::Most;

my $HERE   = dirname(File::Spec->rel2abs($0));
my $ROOT   = File::Spec->catdir($HERE, File::Spec->updir());
my $SCRIPT = File::Spec->catfile($ROOT, 'bin', 'submit_dmarc_report');
my $LIB    = File::Spec->catdir($ROOT, 'lib');
my $CONF   = File::Spec->catdir($HERE, 'conf', 'dmarc');

my $FORGED = File::Spec->catfile($CONF, 'bandsman-forgeries.xml');

BAIL_OUT("Cannot find $SCRIPT") unless(-r $SCRIPT);

my $OURS = '67.205.23.146,34.201.186.177';
my $FROM = 'alerts@bandsman.co.uk';

my $TMP = tempdir(CLEANUP => 1);

sub slurp {
	my ($path) = @_;

	open(my $fh, '<:raw', $path) or return '';
	local $/;
	my $bytes = <$fh>;
	close($fh);

	return $bytes // '';
}

sub write_file {
	my ($path, $text) = @_;

	open(my $fh, '>:raw', $path) or die "Cannot write $path: $!";
	print {$fh} $text;
	close($fh) or die "Cannot close $path: $!";

	return $path;
}

# The contacts that WHOIS would give, so the run is offline and repeatable.
# DigitalOcean wants the web form rather than e-mail, as the provider table
# records.  Mobinet has no abuse address, as its live WHOIS answer once had
# none.
my @rows = (
	(map {
		[ $_, 'abuse@digitalocean.com', 'DigitalOcean',
		  'https://www.digitalocean.com/company/contact/abuse' ]
	} qw(64.227.112.18 167.99.176.209 159.223.238.217 157.230.88.49 134.209.124.108 143.198.103.106)),
	[ '124.243.185.192', 'abuse@huawei.com', 'Huawei Cloud', '' ],
	[ '202.131.237.181', '',                 'Mobinet LLC',   '' ],
);

my $MAP = write_file(
	File::Spec->catfile($TMP, 'contacts.tsv'),
	join('', map { join("\t", @{ $_ }) . "\n" } @rows),
);

# The programme is run by a runner that loads the class, replaces the one
# method that uses the network, and then runs the script in the same process.
my $RUNNER = File::Spec->catfile($TMP, 'offline-runner.pl');
write_file($RUNNER, <<'RUNNER');
use strict;
use warnings;

# The first two are for this runner; the rest belong to the script.
my ($map_file, $script, @args) = @ARGV;

use Email::Abuse::Investigator::DMARC;

my %map;
open(my $map, '<', $map_file) or die "Cannot read $map_file: $!";
while(my $line = <$map>) {
	chomp($line);
	next unless(length($line));
	my ($ip, $abuse, $org, $form) = split(/\t/, $line);
	$map{$ip} = {
		'org'     => $org,
		'abuse'   => $abuse,
		'form'    => $form,
		'country' => 'US',
		'rdns'    => '',
	};
}
close($map);

{
	no warnings 'redefine';
	local *Email::Abuse::Investigator::DMARC::_lookup_contact = sub {
		my ($self, $ip) = @_;
		return $map{$ip};
	};
	$0 = $script;
	@ARGV = @args;
	do $script;
}

die "the script returned without exiting\n";
RUNNER

# Run the programme, return (exit status, stdout, stderr).
sub run_script {
	my $env = (ref($_[0]) eq 'HASH') ? shift : {};
	my (@args) = @_;

	my $out = File::Spec->catfile($TMP, 'stdout.txt');
	my $err = File::Spec->catfile($TMP, 'stderr.txt');

	my $pid = fork();
	die "fork: $!" unless(defined($pid));

	if(!$pid) {
		open(STDOUT, '>', $out) or exit 127;
		open(STDERR, '>', $err) or exit 127;
		delete $ENV{'DMARC_EXPECTED'};
		delete $ENV{'DMARC_CONTACT'};
		$ENV{$_} = $env->{$_} foreach(keys %{ $env });
		exec($^X, "-I$LIB", $RUNNER, $MAP, $SCRIPT, @args) or exit 127;
	}

	waitpid($pid, 0);

	return ($? >> 8, slurp($out), slurp($err));
}

# A stub SMTP server on the loopback address: it says yes to everything and
# writes the conversation to a file, so a test can see what was sent.
sub fake_smtp {
	my $log = File::Spec->catfile($TMP, 'smtp-' . int(rand(1_000_000)) . '.txt');

	my $server = IO::Socket::INET->new(
		'LocalAddr' => '127.0.0.1',
		'LocalPort' => 0,
		'Proto'     => 'tcp',
		'Listen'    => 5,
		'ReuseAddr' => 1,
	) or die "Cannot listen on the loopback address: $!";

	my $port = $server->sockport();

	my $pid = fork();
	die "fork: $!" unless(defined($pid));

	unless($pid) {
		open(my $log_fh, '>', $log) or exit 1;
		# Raw, so Windows does not turn the \r\n of the dialogue into \r\r\n.
		binmode($log_fh);
		my $selector = IO::Select->new($server);
		# A quiet second ends the server, so a test never waits on it.
		while(my @ready = $selector->can_read(2)) {
			my $client = $server->accept() or last;
			print {$client} "220 test.invalid ESMTP ready\r\n";
			while(my $line = <$client>) {
				print {$log_fh} $line;
				if($line =~ /^(?:EHLO|HELO)\b/i) {
					print {$client} "250 test.invalid\r\n";
				} elsif($line =~ /^DATA\b/i) {
					print {$client} "354 Go ahead\r\n";
					while(my $body = <$client>) {
						print {$log_fh} $body;
						last if($body eq ".\r\n" || $body eq ".\n");
					}
					print {$client} "250 Queued\r\n";
				} elsif($line =~ /^QUIT\b/i) {
					print {$client} "221 Bye\r\n";
					last;
				} else {
					print {$client} "250 OK\r\n";
				}
			}
			close($client);
			$selector = IO::Select->new($server);
		}
		close($log_fh);
		exit 0;
	}

	close($server);

	return ($port, $pid, $log);
}

# Wait for the stub server and return what it heard.
sub smtp_log {
	my ($pid, $log) = @_;

	waitpid($pid, 0);

	return slurp($log);
}

subtest '--xarf v4 is in the help text' => sub {
	my ($status, $stdout) = run_script('--help');

	is($status, 0, 'exit status 0');
	like($stdout, qr/--xarf/, 'the option is listed');
	like($stdout, qr/v3/, 'and names version 3');
	like($stdout, qr/v4/, 'and version 4');
	like($stdout, qr/--email-form-desks/, 'the flag for the web-form desks is listed');
};

subtest '--dry-run names each abuse desk and sends nothing' => sub {
	my ($status, $stdout, $stderr) = run_script(
		'--dry-run', '--ours' => $OURS, '--from' => $FROM, '--xarf' => 'v4', $FORGED,
	);

	is($status, 0, 'exit status 0');
	like($stdout, qr/DRY RUN/, 'it says that nothing is sent');
	like($stdout, qr/X-ARF version\s*:\s*v4/, 'the version it would use');
	like($stdout, qr/abuse\@huawei\.com/, 'the Huawei desk, which takes e-mail');
	like($stdout, qr/Organisation\s*:\s*Huawei Cloud/, 'with its name');
	like($stdout, qr/Addresses\s*:\s*1/, 'and its one address');
	like($stdout,
		qr/bandsman\.co\.uk-2026-12-12-124\.243\.185\.192\.xarf\.json/,
		'one attachment for each address');
	unlike($stdout, qr/^Sent/m, 'nothing was sent');
	like($stderr, qr/No abuse contact was found for Mobinet LLC/,
		'a group with no abuse address is named on stderr');
};

subtest 'a desk that wants the web form is named, not sent' => sub {
	my ($status, $stdout, $stderr) = run_script(
		'--dry-run', '--ours' => $OURS, '--from' => $FROM, $FORGED,
	);

	is($status, 0, 'exit status 0: a skipped desk is not a failure');
	like($stderr, qr/DigitalOcean wants the web form, not e-mail/,
		'it says that the desk wants the form');
	like($stderr, qr/no report is sent for 6 address\(es\)/,
		'and how many addresses that leaves');
	like($stderr, qr{https://www\.digitalocean\.com/company/contact/abuse},
		'the form URL is printed');
	like($stderr, qr/--email-form-desks/,
		'and the flag that would send it anyway');
	like($stderr, qr/may refuse it/, 'with the warning that e-mail is refused');
	unlike($stdout, qr/abuse\@digitalocean\.com/, 'the desk is not in the send list');
};

subtest '--email-form-desks sends to the desk and repeats the form' => sub {
	my ($status, $stdout, $stderr) = run_script(
		'--dry-run', '--ours' => $OURS, '--from' => $FROM,
		'--xarf' => 'v4', '--email-form-desks', $FORGED,
	);

	is($status, 0, 'exit status 0');
	like($stdout, qr/abuse\@digitalocean\.com/, 'the DigitalOcean desk is in the list');
	like($stdout, qr/Organisation\s*:\s*DigitalOcean/, 'with its name');
	like($stdout, qr/Addresses\s*:\s*6/, 'and its six addresses');
	like($stdout, qr{Web form\s*:\s*https://www\.digitalocean\.com},
		'the form URL is shown with the desk');
	like($stdout,
		qr/bandsman\.co\.uk-2026-12-12-64\.227\.112\.18\.xarf\.json/,
		'one attachment for each of its addresses');
	like($stderr, qr/the message to abuse\@digitalocean\.com may be refused/,
		'and the warning is on stderr');
	like($stderr, qr{Use the form to be sure: https://www\.digitalocean\.com},
		'with the form URL');
	unlike($stdout, qr/^Sent/m, 'nothing was sent');
};

subtest 'the arguments are checked before any work is done' => sub {
	my ($status, $stdout, $stderr) = run_script($FORGED);
	is($status, 2, 'no sending addresses: exit status 2');
	like($stderr, qr/no sending addresses/, 'and it says why');
	is($stdout, '', 'nothing is printed');

	($status, $stdout, $stderr) = run_script('--ours' => $OURS, $FORGED);
	is($status, 2, 'no address to report from: exit status 2');
	like($stderr, qr/--from ADDRESS is required/, 'and it says why');

	($status, $stdout, $stderr) = run_script(
		'--ours' => $OURS, '--from' => 'not-an-address', $FORGED,
	);
	is($status, 2, 'an address that is not one: exit status 2');
	like($stderr, qr/does not look like an email address/, 'and it says so');

	($status, $stdout, $stderr) = run_script(
		'--ours' => $OURS, '--from' => $FROM, '--xarf' => 'v5', $FORGED,
	);
	is($status, 2, 'an unknown X-ARF version: exit status 2');
	like($stderr, qr/unknown X-ARF version 'v5'/, 'and it says which one');

	($status, $stdout, $stderr) = run_script('--ours' => $OURS, '--from' => $FROM);
	is($status, 2, 'no report file: exit status 2');
	like($stderr, qr/no report files/, 'and it says so');
};

subtest 'the sending addresses can come from the environment' => sub {
	my ($status, $stdout) = run_script(
		{ 'DMARC_EXPECTED' => $OURS },
		'--dry-run', '--from' => $FROM, $FORGED,
	);

	is($status, 0, 'DMARC_EXPECTED is used when --ours is not given');
	like($stdout, qr/abuse\@huawei\.com/, 'and the groups are found');
};

subtest 'a file that is not a report is passed over' => sub {
	my $junk = write_file(File::Spec->catfile($TMP, 'not-a-report.xml'), "Country,City\nGB,London\n");

	my ($status, $stdout, $stderr) = run_script(
		'--dry-run', '--ours' => $OURS, '--from' => $FROM, $junk, $FORGED,
	);

	is($status, 0, 'the real report is still read');
	like($stderr, qr/Skipping not-a-report\.xml/, 'the other file is named');
	like($stdout, qr/abuse\@huawei\.com/, 'and its groups are shown');
};

subtest 'each message reaches its abuse desk with the reports attached' => sub {
	my ($port, $server, $log) = fake_smtp();

	my ($status, $stdout, $stderr) = run_script(
		'--ours' => $OURS, '--from' => $FROM, '--bcc', '--email-form-desks',
		'--smtp' => "127.0.0.1:$port", '--timeout' => 5, $FORGED,
	);
	my $sent = smtp_log($server, $log);

	is($status, 0, 'exit status 0');
	unlike($stderr, qr/SMTP/, 'no send went wrong') or diag($stderr);
	like($stderr, qr/No abuse contact was found for Mobinet LLC/,
		'and the desk with no address is named');
	like($stdout, qr/Sent   : abuse\@digitalocean\.com/,
		'the DigitalOcean message went, because the flag asked for it');
	like($stdout, qr/Sent   : abuse\@huawei\.com/, 'and the Huawei one');
	like($stdout, qr/Done: 2 sent, 0 failed/, 'the summary counts both');

	like($sent, qr/RCPT TO:<abuse\@digitalocean\.com>/, 'the desk is an envelope recipient');
	like($sent, qr/RCPT TO:<abuse\@huawei\.com>/, 'and so is the other');
	like($sent, qr/RCPT TO:<\Q$FROM\E>/, 'the --bcc address gets a copy');
	like($sent, qr/^From: \Q$FROM\E\r?$/m, 'the From header says who reports');
	like($sent, qr/^To: abuse\@digitalocean\.com\r?$/m, 'and the To header says who is told');
	like($sent, qr/Content-Type: application\/json; name="bandsman\.co\.uk-2026-12-12-64\.227\.112\.18\.xarf\.json"/,
		'the X-ARF report is attached by name');
	like($sent, qr/Content-Type: text\/plain/, 'with a readable part beside it');
	like($sent, qr/Source addresses:/, 'which lists the addresses');
};

subtest 'a relay that refuses the connection fails the run' => sub {
	my ($status, $stdout, $stderr) = run_script(
		'--ours' => $OURS, '--from' => $FROM,
		'--smtp' => '127.0.0.1:9', '--timeout' => 2, $FORGED,
	);

	is($status, 1, 'exit status 1');
	like($stderr, qr/SMTP connect to 127\.0\.0\.1:9 failed/, 'and it says why');
	like($stdout, qr/FAILED : abuse\@huawei\.com/, 'each desk sent to is reported as failed');
	like($stdout, qr/Done: 0 sent, 1 failed/, 'and the summary counts them');
	unlike($stdout, qr/FAILED : abuse\@digitalocean\.com/,
		'the web-form desk was not sent to, so it cannot fail');
};

done_testing();
