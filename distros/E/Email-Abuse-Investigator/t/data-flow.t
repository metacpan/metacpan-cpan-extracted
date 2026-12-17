#!/usr/bin/env perl

# Data-flow tests: where each value is defined, used and destroyed, and whether
# files and sockets are released on every path.  No network calls.
#
# A TODO block here is a data-flow defect that exists today.  The matching
# line in the source carries a "# TODO: Data Flow Anomaly" comment.  When the
# defect is fixed, remove both.

use strict;
use warnings;

use Errno qw(EPERM);
use Fcntl qw(:flock);
use File::Spec;
use File::Temp qw(tempdir);
use MIME::Base64 qw(decode_base64);
use Readonly;
use Scalar::Util qw(weaken);
use Socket qw(AF_UNIX SOCK_STREAM PF_UNSPEC);
use Test::Mockingbird qw(mock_scoped);
use Test::Most;
use Test::Permissions qw(can_revoke_read can_revoke_write can_revoke_create with_revoked);
use Test::Returns qw(returns_ok);

use Email::Abuse::Investigator;
use Email::Abuse::Investigator::DMARC;
use Email::Abuse::Investigator::DMARC::XARF;
use Email::Abuse::Investigator::Sender;

Readonly::Scalar my $CLASS       => 'Email::Abuse::Investigator';
Readonly::Scalar my $PUBLIC_IP   => '91.198.174.20';
Readonly::Scalar my $OUR_IP      => '192.0.2.1';
Readonly::Scalar my $FORGER_IP   => '192.0.2.10';
Readonly::Scalar my $REPORTER    => 'alerts@example.org';
Readonly::Scalar my $ABUSE       => 'abuse@example.net';
Readonly::Scalar my $TOO_BIG     => 6 * 1024 * 1024;    # over the 5 MiB report limit
Readonly::Scalar my $ALARM_SECS  => 5;

Readonly::Hash my %config => (
	can_count_fds => -d '/proc/self/fd' ? 1 : 0,
	is_windows    => $^O eq 'MSWin32' ? 1 : 0,
);

{
	package Local::DMARC;
	our @ISA = ('Email::Abuse::Investigator::DMARC');
	sub _lookup_contact { return { 'abuse' => 'abuse@example.net', 'org' => 'Example', 'rdns' => 'h.example' } }
}

# A socket whose write fails the way a firewall makes it fail
{
	package Local::DeadSocket;
	require IO::Socket;
	our @ISA = ('IO::Socket');
	sub print { $! = Errno::EPERM(); return 0 }
}

# A path object, so that a test can act between a file test and the open
{
	package Local::Path;
	use overload '""' => sub {
		my $self = shift;
		$self->{uses}++;
		$self->{hook}->() if $self->{hook} && $self->{uses} == $self->{fire_at};
		return $self->{path};
	}, fallback => 1;
}

# An SMTP connection that refuses the recipient, and records what is done to it
{
	package Local::SMTP;
	my @calls;
	sub calls    { return @calls }
	sub new      { @calls = (); return bless {}, shift }
	sub mail     { push @calls, 'mail'; return 1 }
	sub to       { push @calls, 'to'; return 0 }
	sub quit     { push @calls, 'quit'; return 1 }
	sub close    { push @calls, 'close'; return 1 }
	sub DESTROY  { push @calls, 'destroy' }
}

# --------------------------------------------------------------------- helpers

sub flush_cache {
	CHI->new(driver => 'Memory', global => 1)->clear() if eval { require CHI; 1 };
	return;
}

# Replace every network seam.  The guard restores them when it goes away.
sub quiet_network {
	my %answer = @_;

	flush_cache();
	return mock_scoped(
		"${CLASS}::_reverse_dns"            => $answer{rdns}    // sub { 'mail.example.com' },
		"${CLASS}::_resolve_host"           => $answer{resolve} // sub { $PUBLIC_IP },
		"${CLASS}::_whois_ip"               => $answer{whois}   // sub { { org => 'Net Org', abuse => $ABUSE, country => 'NL' } },
		"${CLASS}::_domain_whois"           => $answer{domain}  // sub { undef },
		"${CLASS}::_raw_whois"              => sub { undef },
		"${CLASS}::_rdap_lookup"            => sub { {} },
		"${CLASS}::_follow_redirect_chain"  => sub { undef },
		"${CLASS}::_parallel_resolve_hosts" => sub { },
	);
}

sub message {
	my %part = @_;

	return "Received: from x (x [$PUBLIC_IP]) by y with ESMTP id Q1 for <me\@recipient.test>\n"
		. 'From: ' . ($part{from} // 'sender@spam.test') . "\n"
		. ($part{headers} // '')
		. "Subject: s\n\n"
		. ($part{body} // "http://one.test/\n");
}

# Descriptors open in this process; always 0 where that cannot be counted
sub open_fds {
	return 0 unless $config{can_count_fds};
	opendir(my $dh, '/proc/self/fd') or die "/proc/self/fd: $!";
	return scalar(() = readdir($dh));
}

sub report_xml {
	my $ip = shift // $FORGER_IP;

	return '<feedback><report_metadata><org_name>example</org_name><report_id>r1</report_id>'
		. '<date_range><begin>86400</begin><end>172799</end></date_range></report_metadata>'
		. '<policy_published><domain>example.org</domain></policy_published><record><row>'
		. "<source_ip>$ip</source_ip><count>2</count><policy_evaluated><dkim>fail</dkim>"
		. '<spf>fail</spf></policy_evaluated></row></record></feedback>';
}

sub write_file {
	my ($path, $text) = @_;

	open(my $fh, '>:raw', $path) or die "$path: $!";
	print {$fh} $text;
	close($fh) or die "$path: $!";
	return $path;
}

sub slurp {
	my $path = shift;

	open(my $fh, '<:raw', $path) or die "$path: $!";
	local $/;
	return scalar <$fh>;
}

sub reader { return Local::DMARC->new(ours => [ $OUR_IP ]) }

# A directory holding one report, and a reader that has parsed it
sub loaded {
	my $dir = tempdir(CLEANUP => 1);
	my $file = write_file(File::Spec->catfile($dir, 'r.xml'), report_xml());
	return ($dir, $file, reader()->parse_report($file));
}

sub warnings_from(&) {
	my $code = shift;
	my @warnings;

	local $SIG{__WARN__} = sub { push @warnings, @_ };
	$code->();
	return join('', @warnings);
}

# ============================================ message data: define, use, kill

subtest 'the caller keeps its message, $_ and $@' => sub {
	my $guard = quiet_network();
	my $raw = message(body => "text\x{01} http://one.test/\n");
	my $original = $raw;

	local $_ = 'mine';
	eval { die "earlier\n" };
	my $obj = $CLASS->new()->parse_email(\$raw);
	is($@, "earlier\n", 'parse_email() leaves $@ alone');
	is($raw, $original, 'the string behind the reference is not edited');

	$obj->report();
	is($_, 'mine', 'report() leaves $_ alone');
	is($/, "\n", 'and $/');
};

subtest 'each result is computed once, then killed by a new message' => sub {
	my %calls;
	my $guard = quiet_network(
		whois => sub { $calls{whois}++; return { org => 'Net Org', abuse => $ABUSE } },
		rdns  => sub { $calls{rdns}++;  return 'mail.example.com' },
	);
	my $obj = $CLASS->new()->parse_email(message());

	my @first_urls = $obj->embedded_urls();
	my $first_risk = $obj->risk_assessment();
	$obj->report();
	my %after_first = %calls;
	$obj->report();
	is_deeply(\%calls, \%after_first, 'a second report() does no lookup');
	is($obj->risk_assessment(), $first_risk, 'the risk is the same stored value');

	flush_cache();
	$obj->parse_email(message(body => "http://two.test/\n"));
	isnt($obj->risk_assessment(), $first_risk, 'a new message defines a new risk');
	is_deeply([ map { $_->{url} } $obj->embedded_urls() ], [ 'http://two.test/' ], 'and new URLs');
	cmp_ok($calls{rdns}, '>', $after_first{rdns}, 'and looks the sender up again');

	returns_ok($obj->originating_ip(), { type => 'hashref' }, 'originating_ip');
	returns_ok([ $obj->abuse_contacts() ], { type => 'arrayref' }, 'abuse_contacts');
};

subtest 'domain results do not alias the per-message cache' => sub {
	my $guard = quiet_network();
	my $obj = $CLASS->new()->parse_email(message());
	my ($domain) = $obj->mailto_domains();

	$domain->{web_org} = 'changed';
	is($obj->{_domain_info}{ $domain->{domain} }{web_org}, 'Net Org', 'the cached analysis is separate');
};

subtest 'no state survives into the next message' => sub {
	my $guard = quiet_network();
	my $old = message(headers => "X-Mailer: old\n", body => "http://old.test/\n");

	for my $case (
		[ 'an HTML message', message(headers => "Content-Type: text/html\n", body => "<a href=\"http://new.test/\">x</a>\n") ],
		[ 'a multipart message', message(headers => "Content-Type: multipart/mixed; boundary=b\n",
			body => "--b\nContent-Type: text/plain\n\nhttp://new.test/\n--b--\n") ],
		[ 'an empty message', '' ],
	) {
		my ($name, $next) = @{ $case };
		my $obj = $CLASS->new()->parse_email($old);
		$obj->embedded_urls();
		$obj->parse_email($next);
		my $leaked = grep { $_->{url} =~ /old\.test/ } $obj->embedded_urls();

		local $TODO = 'parse_email() does not reset the headers and body';
		is($leaked, 0, "$name carries no URL from the one before");
	}

	my $obj = $CLASS->new()->parse_email($old);
	$obj->parse_email('');
	is_deeply([ $obj->sending_software() ], [], 'software clues are reset');
	local $TODO = 'parse_email() does not reset the headers';
	is($obj->header_value('x-mailer'), undef, 'headers are reset');
};

subtest 'the trusted_relays list is the caller\'s own array' => sub {
	my @relays;
	my $guard = quiet_network();
	my $obj = $CLASS->new(trusted_relays => \@relays)->parse_email(message());

	push @relays, $PUBLIC_IP;
	is($obj->originating_ip(), undef, 'a later change by the caller is used (no copy is taken)');
};

# ============================================== lookup results through caches

subtest 'an unresolved host reads the same from the cache' => sub {
	eval { require Net::DNS; require CHI; 1 } or plan(skip_all => 'needs Net::DNS and CHI');
	flush_cache();
	my $guard = mock_scoped('Net::DNS::Resolver::search' => sub { undef });
	my $obj = $CLASS->new();

	is($obj->_resolve_host('dead.test'), undef, 'the first lookup gives undef');
	my $second = $obj->_resolve_host('dead.test');
	TODO: {
		local $TODO = 'the cache stores undef as an empty string';
		is($second, undef, 'the cached answer is undef too');
	}
};

subtest 'a domain that did not resolve cannot stop a later report' => sub {
	eval { require Net::DNS; require CHI; 1 } or plan(skip_all => 'needs Net::DNS and CHI');
	flush_cache();
	my $guard = mock_scoped(
		'Net::DNS::Resolver::search' => sub { undef },
		'IO::Socket::INET::new'      => sub { undef },
	);
	my $guard_ip = eval { require IO::Socket::IP; 1 }
		? mock_scoped('IO::Socket::IP::new' => sub { undef }) : undef;
	$CLASS->new()->parse_email(message(from => 'a@dead.test', body => "x\n"))->mailto_domains();
	my $next = $CLASS->new()->parse_email(message(body => "http://dead.test/\n"));

	local $TODO = 'the empty string from the cache reaches _raw_whois(), which croaks';
	lives_ok { $next->embedded_urls() } 'embedded_urls() survives';
};

subtest 'parallel DNS keeps the owner of each URL host' => sub {
	eval { require AnyEvent::DNS; 1 } or plan(skip_all => 'needs AnyEvent::DNS');
	{
		package Local::Resolver;
		sub resolve { my (undef, $host, undef, $done) = @_; $done->([ $host, 'a', 'in', 60, '91.198.174.20' ]) }
	}
	flush_cache();
	my $guard = mock_scoped(
		'AnyEvent::DNS::resolver' => sub { bless {}, 'Local::Resolver' },
		"${CLASS}::_whois_ip"     => sub { { org => 'Net Org', abuse => $ABUSE } },
		"${CLASS}::_domain_whois" => sub { undef },
		"${CLASS}::_resolve_host" => sub { $PUBLIC_IP },
	);
	my @urls = $CLASS->new()->parse_email(message(body => "http://one.test/ http://two.test/\n"))->embedded_urls();

	is_deeply([ map { $_->{ip} } @urls ], [ ($PUBLIC_IP) x 2 ], 'the address is used');
	local $TODO = 'the parallel step stores only the address, so WHOIS is skipped';
	is_deeply([ map { $_->{abuse} } @urls ], [ ($ABUSE) x 2 ], 'and the abuse contact is looked up');
};

subtest 'domain WHOIS adds to the IP owner, and does not replace it' => sub {
	my $guard = quiet_network(
		whois  => sub { { org => 'Net Org', country => 'NL' } },
		domain => sub { "Registrar: Reg Co\nRegistrar Abuse Contact Email: reg\@registrar.test\n" },
	);
	my ($url) = $CLASS->new()->parse_email(message())->embedded_urls();

	is($url->{abuse}, 'reg@registrar.test', 'the abuse address comes from the registrar');
	local $TODO = 'the whole IP record is overwritten before org and country are read';
	is($url->{org}, 'Net Org', 'the host organisation is kept');
	is($url->{country}, 'NL', 'and the country');
};

subtest 'a hop with no address is shown as unknown' => sub {
	my $guard = quiet_network();
	my $report = $CLASS->new()->parse_email(
		"Received: by mx.test with ESMTP id ABC123\nFrom: a\@b.test\n\nx\n")->report();

	like($report, qr/Server ID\s+: ABC123/, 'the id is reported');
	local $TODO = '_sanitise_output() returns an empty string, so the "(unknown)" default is dead';
	like($report, qr/^  IP\s+: \(unknown\)$/m, 'the missing address says so');
};

# ============================================================ sockets: O, U, C

subtest 'the WHOIS socket is closed on every path' => sub {
	plan(skip_all => 'no Unix socket pairs here') if $config{is_windows};
	require IO::Socket;
	my $class = eval { require IO::Socket::IP; 1 } ? 'IO::Socket::IP' : 'IO::Socket::INET';
	my $obj = $CLASS->new(timeout => 1);

	my $pair = sub {
		return IO::Socket->new()->socketpair(AF_UNIX, SOCK_STREAM, PF_UNSPEC);
	};

	for my $case (
		[ 'an answer',   sub { my ($peer) = @_; $peer->syswrite("owner: x\n"); $peer->shutdown(1) }, "owner: x\n" ],
		[ 'no data',     sub { my ($peer) = @_; $peer->shutdown(1) }, undef ],
		[ 'a time-out',  sub { }, undef ],
	) {
		my ($name, $script, $expected) = @{ $case };
		my ($near, $peer) = $pair->();
		$script->($peer);
		my $guard = mock_scoped("${class}::new" => sub { $near });

		is($obj->_raw_whois('example.test', 'whois.test'), $expected, "$name: result");
		ok(!defined(fileno($near)), "$name: socket closed");
	}

	{
		my ($near, $peer) = $pair->();
		bless $near, 'Local::DeadSocket';
		my $guard = mock_scoped("${class}::new" => sub { $near });

		is($obj->_raw_whois('example.test'), undef, 'EPERM on write: no result');
		ok(!defined(fileno($near)), 'EPERM on write: socket closed');
	}

	{
		my ($weak, $peer);
		my $guard = mock_scoped(
			"${class}::new" => sub { (my $near, $peer) = $pair->(); weaken($weak = $near); return $near },
			'IO::Select::can_read' => sub { die "interrupted\n" },
		);
		my $before = open_fds();

		throws_ok { $obj->_raw_whois('example.test') } qr/interrupted/, 'an exception passes through';
		is($weak, undef, 'and the socket is destroyed');
		undef $peer;    # the test's own end of the pair
		is(open_fds(), $before, 'with no descriptor left open');
	}
};

# ================================================= DMARC input: check and use

subtest 'a report that cannot be read changes nothing' => sub {
	my ($dir, $file, $dmarc) = loaded();
	my $before_records = [ $dmarc->records() ];
	my $other = write_file(File::Spec->catfile($dir, 'o.xml'), report_xml());

	SKIP: {
		skip 'chmod cannot take read access away here', 3 unless can_revoke_read($dir);
		with_revoked(read => $other, sub {
			my $fds = open_fds();
			throws_ok { $dmarc->parse_report($other) } qr/not readable/, 'EACCES is reported';
			is(open_fds(), $fds, 'no descriptor left open');
		});
		is_deeply([ $dmarc->records() ], $before_records, 'records unchanged');
	}
	throws_ok { $dmarc->parse_report('<feedback><broken') } qr/DMARC report/, 'broken XML is refused';
	is_deeply([ $dmarc->records() ], $before_records, 'records still unchanged');
};

subtest 'the report changes between the checks and the open' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $path = File::Spec->catfile($dir, 'r.xml');

	# Count how often a good read uses the path; the last use is the open
	write_file($path, report_xml());
	my $probe = bless { path => $path, uses => 0 }, 'Local::Path';
	reader()->_read_file($probe);
	my $last = $probe->{uses};

	my $racing = sub {
		my $hook = shift;
		write_file($path, report_xml());
		return bless { path => $path, uses => 0, fire_at => $last, hook => $hook }, 'Local::Path';
	};

	my $fds = open_fds();
	my $gone = $racing->(sub { unlink $path });
	throws_ok { reader()->_read_file($gone) } qr/open/i, 'deleted: fails cleanly';

	SKIP: {
		skip 'chmod cannot take read access away here', 1 unless can_revoke_read($dir);
		my $locked = $racing->(sub { chmod 0, $path });
		throws_ok { reader()->_read_file($locked) } qr/open/i, 'made unreadable: fails cleanly';
		chmod 0600, $path;
	}
	is(open_fds(), $fds, 'no descriptor left open');

	my $grown = $racing->(sub { write_file($path, report_xml() . (' ' x $TOO_BIG)) });
	my $xml = reader()->_read_file($grown);
	throws_ok { reader()->parse_report($xml) } qr/too large/, 'grown: the size is checked again';
};

subtest 'compressed input is released after good and bad reads' => sub {
	eval { require IO::Compress::Gzip; require IO::Compress::Zip; 1 }
		or plan(skip_all => 'needs IO::Compress');
	my $dir = tempdir(CLEANUP => 1);
	my $xml = report_xml();
	my $gz = File::Spec->catfile($dir, 'r.xml.gz');
	my $zip = File::Spec->catfile($dir, 'r.zip');
	IO::Compress::Gzip::gzip(\$xml => $gz) or die 'gzip failed';
	IO::Compress::Zip::zip(\$xml => $zip, Name => 'r.xml') or die 'zip failed';
	my $cut = write_file(File::Spec->catfile($dir, 'cut.xml.gz'), substr(slurp($gz), 0, 40));
	my $fds = open_fds();

	is(scalar(() = reader()->parse_report($gz)->records()), 1, 'gzip read');
	is(scalar(() = reader()->parse_report($zip)->records()), 1, 'zip read');
	throws_ok { reader()->parse_report($cut) } qr/Cannot read/, 'damaged gzip refused';
	is(open_fds(), $fds, 'no descriptor left open');
};

subtest 'DMARC results are fresh and hold no private data' => sub {
	my (undef, $file, $dmarc) = loaded();
	my @first = $dmarc->abuse_groups();

	ok(!exists $first[0]{_seen}, 'the working hash is deleted');
	$first[0]{total} = 0;
	my ($second) = $dmarc->abuse_groups();
	is($second->{total}, 2, 'a change to one result does not reach the next');
	returns_ok([ $dmarc->abuse_groups() ], { type => 'arrayref' }, 'abuse_groups');

	my @ours = ($OUR_IP);
	my $copy = Local::DMARC->new(ours => \@ours);
	push @ours, $FORGER_IP;
	$copy->parse_report($file);
	is(scalar(() = $copy->forgeries()), 1, '"ours" is copied at construction');
};

# ================================================================= X-ARF files

subtest 'evidence that has gone or cannot be read stops xarf() cleanly' => sub {
	my ($dir, $file, $dmarc) = loaded();
	my %args = (dir => $dir, contact => $REPORTER);
	my $fds = open_fds();

	SKIP: {
		skip 'chmod cannot take read access away here', 1 unless can_revoke_read($dir);
		with_revoked(read => $file, sub {
			throws_ok { $dmarc->xarf(%args) } qr/open/i, 'unreadable evidence';
		});
	}
	unlink $file;
	throws_ok { $dmarc->xarf(%args) } qr/open/i, 'deleted evidence';
	is(open_fds(), $fds, 'no descriptor left open');
	is_deeply([ glob(File::Spec->catfile($dir, 'v3', '*')) ], [], 'and no partial file');
};

subtest 'the evidence is the content that the records came from' => sub {
	my (undef, $file, $dmarc) = loaded();
	my $parsed = slurp($file);
	write_file($file, report_xml('203.0.113.99'));
	my $writer = Email::Abuse::Investigator::DMARC::XARF->new(contact => $REPORTER);
	my ($group) = $dmarc->abuse_groups();

	my $attached = eval {
		my ($built) = $writer->v3($group, [ $dmarc->forgeries() ]);
		decode_base64($built->{document}{Report}{Samples}[0]{Payload});
	};
	local $TODO = 'the file is read again later, with no check that it is unchanged';
	ok(!defined($attached) || $attached eq $parsed, 'a replaced file is not attached silently');
};

subtest 'building documents does not change the group or the records' => sub {
	my (undef, undef, $dmarc) = loaded();
	my ($group) = $dmarc->abuse_groups();
	my @records = $dmarc->forgeries();
	my @before = (explain($group), explain(\@records));
	my $writer = Email::Abuse::Investigator::DMARC::XARF->new(contact => $REPORTER);

	$writer->v3($group, \@records);
	$writer->v4($group, \@records);
	is_deeply([ explain($group), explain(\@records) ], \@before, 'inputs unchanged');
};

subtest 'write access is lost while xarf() is running' => sub {
	my ($dir, undef, $dmarc) = loaded();
	plan(skip_all => 'chmod cannot take create access away here') unless can_revoke_create($dir);
	my $where = File::Spec->catdir($dir, 'v3');
	my $original = \&Email::Abuse::Investigator::DMARC::XARF::v3;
	# runs after make_path() has checked the directory, before the open
	my $guard = mock_scoped('Email::Abuse::Investigator::DMARC::XARF::v3' => sub {
		my @built = $original->(@_);
		chmod 0500, $where;
		return @built;
	});
	my $fds = open_fds();

	throws_ok { $dmarc->xarf(dir => $dir, contact => $REPORTER) } qr/open/i, 'EACCES is reported';
	chmod 0700, $where;
	is(open_fds(), $fds, 'no descriptor left open');
	is_deeply([ glob(File::Spec->catfile($where, '*')) ], [], 'no partial file');
};

subtest 'an unwritable target stops xarf() and keeps its content' => sub {
	my ($dir, undef, $dmarc) = loaded();
	plan(skip_all => 'chmod cannot take write access away here') unless can_revoke_write($dir);
	my ($path) = $dmarc->xarf(dir => $dir, contact => $REPORTER);
	write_file($path, 'keep me');

	with_revoked(write => $path, sub {
		my $fds = open_fds();
		throws_ok { $dmarc->xarf(dir => $dir, contact => $REPORTER) } qr/open/i, 'EACCES is reported';
		is(open_fds(), $fds, 'no descriptor left open');
	});
	is(slurp($path), 'keep me', 'the old content is untouched');
};

subtest 'xarf() respects a lock held by another writer' => sub {
	plan(skip_all => 'needs flock and alarm') if $config{is_windows};
	my ($dir, undef, $dmarc) = loaded();
	my ($path) = $dmarc->xarf(dir => $dir, contact => $REPORTER);
	write_file($path, 'being written');
	open(my $holder, '<', $path) or die "$path: $!";
	flock($holder, LOCK_EX) or die "flock: $!";

	eval {
		local $SIG{ALRM} = sub { die "waited\n" };
		alarm $ALARM_SECS;
		$dmarc->xarf(dir => $dir, contact => $REPORTER);
		alarm 0;
	};
	alarm 0;
	my $content = slurp($path);
	close($holder);

	local $TODO = 'no output file is locked';
	is($content, 'being written', 'the locked file is not overwritten');
};

# ====================================================================== Sender

sub mail_to {
	my ($sender, %args) = @_;
	return $sender->send(to => $ABUSE, message => 'body', smtp_host => 'relay.test', smtp_port => 25, %args);
}

subtest 'the SMTP connection is released after a refusal' => sub {
	my $guard = mock_scoped('Net::SMTP::new' => sub { Local::SMTP->new() });
	my $sender = Email::Abuse::Investigator::Sender->new(from => $REPORTER);
	my $sent;

	my $warnings = warnings_from { $sent = mail_to($sender) };
	is($sent, 0, 'the send fails');
	like($warnings, qr/RCPT TO failed/, 'with its reason');
	my @calls = Local::SMTP::calls();
	is($calls[-1], 'destroy', 'the object is destroyed');
	TODO: {
		local $TODO = 'neither quit() nor close() is called on failure';
		ok((grep { $_ eq 'quit' || $_ eq 'close' } @calls), 'the connection is closed explicitly');
	}
};

subtest 'the dump file' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $guard = mock_scoped('Net::SMTP::new' => sub { undef });
	my $sender = Email::Abuse::Investigator::Sender->new(from => $REPORTER);
	my $path = File::Spec->catfile($dir, 'dump');
	local $ENV{DF_DUMP} = $path;

	my $fds = open_fds();
	like(warnings_from { mail_to($sender, dump_env => 'DF_DUMP') }, qr/written to/, 'written');
	is(slurp($path), 'body', 'with the message');
	is(open_fds(), $fds, 'and closed');

	SKIP: {
		skip 'chmod cannot take write access away here', 2 unless can_revoke_write($dir);
		with_revoked(write => $path, sub {
			my $warnings = warnings_from { mail_to($sender, dump_env => 'DF_DUMP') };
			unlike($warnings, qr/written to/, 'EACCES: no false claim');
			is(open_fds(), $fds, 'EACCES: no descriptor left open');
		});
	}

	SKIP: {
		skip 'needs /dev/full', 1 unless -c '/dev/full';
		local $ENV{DF_DUMP} = '/dev/full';
		my $warnings = warnings_from { mail_to($sender, dump_env => 'DF_DUMP') };
		local $TODO = 'the result of close() is thrown away';
		unlike($warnings, qr/written to/, 'a full disk is not reported as written');
	}
};

subtest 'optional values are not used while undefined' => sub {
	my $guard = mock_scoped('Net::SMTP::new' => sub { undef });
	my $sender = Email::Abuse::Investigator::Sender->new(from => $REPORTER);

	my $no_port = warnings_from { $sender->send(to => $ABUSE, message => 'x', smtp_host => 'relay.test') };
	my $no_to = warnings_from { $sender->build(subject => 's', parts => []) };
	my $no_type = warnings_from { $sender->build(to => $ABUSE, content_type => [], parts => []) };

	local $TODO = 'used before it is defined';
	unlike($no_port, qr/uninitialized/, 'send() without smtp_port');
	unlike($no_to, qr/uninitialized/, 'build() without to');
	unlike($no_type, qr/uninitialized/, 'build() with an empty content_type');
};

# ========================================================= dmarc_abuse script

subtest 'dmarc_abuse --file-list and a second writer' => sub {
	require FindBin;
	no warnings 'once';
	my $root = File::Spec->catdir($FindBin::Bin, File::Spec->updir());
	my $dir = tempdir(CLEANUP => 1);
	my $in = tempdir(CLEANUP => 1);
	write_file(File::Spec->catfile($in, 'r.xml'), report_xml());
	my $list = File::Spec->catfile($dir, 'list');

	# The lookup runs after the script has checked the list and before it writes
	my $runner = write_file(File::Spec->catfile($dir, 'run.pl'), <<'RUNNER');
use strict;
use warnings;
use Email::Abuse::Investigator::DMARC;
my $script = shift @ARGV;
splice(@ARGV, -1, 0, '--dir');    # the last argument is the report directory
{
	no warnings 'redefine';
	*Email::Abuse::Investigator::DMARC::_lookup_contact = sub {
		if($ENV{DF_RACE}) {
			open(my $fh, '>>', $ENV{DF_RACE}) or die "$ENV{DF_RACE}: $!";
			print {$fh} "written by another process\n";
			close($fh);
		}
		return { abuse => 'abuse@example.net' };
	};
}
do $script;
die "no exit: $@ $!\n";
RUNNER

	my $run = sub {
		local $ENV{DF_RACE} = shift;
		my $script = File::Spec->catfile($root, 'bin', 'dmarc_abuse');
		my $lib = File::Spec->catdir($root, 'lib');
		my $devnull = File::Spec->devnull();
		open(my $saved, '>&', \*STDOUT) or die $!;
		open(STDOUT, '>', $devnull) or die $!;
		system($^X, "-I$lib", $runner, $script, '--ours', $OUR_IP, '--xarf', 'none',
			'--file-list', $list, $in);
		my $status = $? >> 8;
		open(STDOUT, '>&', $saved) or die $!;
		return $status;
	};
	is($run->(''), 1, 'a forgery was found');
	like(slurp($list), qr/r\.xml/, 'the report is listed');

	unlink $list;
	$run->($list);
	my $content = slurp($list);
	local $TODO = 'the list is checked long before it is opened for writing';
	like($content, qr/written by another process/, 'the other content is not overwritten');
};

done_testing();
