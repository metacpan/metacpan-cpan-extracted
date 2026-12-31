#!/usr/bin/env perl

# Each subtest is a short proof: the premises, then one case on each side of
# every boundary that they create.  A second value from the same side would
# prove nothing more, so there is none.

use strict;
use warnings;

use Test::Most;
use Test::Mockingbird;
use Readonly;

use File::Temp qw(tempdir);
use lib 'lib', 't/lib';
use CleanEnv;

use Mail::DMARC::Reporter;

Readonly::Scalar my $CLASS => 'Mail::DMARC::Reporter';
Readonly::Hash my %config => (
	'max_name' => 253,
	'tail' => 256,
	'day' => '2026-12-28',
	'noon' => 1798416000 + 43200,
);

my $dir = tempdir(CLEANUP => 1);

# Call a private helper by name
sub helper
{
	my ($name, @args) = @_;

	no strict 'refs';
	return scalar(&{"${CLASS}::$name"}(@args));
}

# Prove a table of [ argument, expected ] rows for one helper
sub prove_rows
{
	my ($name, @rows) = @_;

	foreach my $row (@rows) {
		my ($input, $expected) = @{$row};
		is(helper($name, $input), $expected, "$name: " . (defined($input) ? "'$input'" : 'undef'));
	}
	return;
}

# P1: an address is printable ASCII without header punctuation or a leading "-".
# P2: it is local@domain.  Valid = P1 and P2; break each once.
subtest '_valid_address' => sub {
	prove_rows('_valid_address',
		[ 'a@b', 1 ], [ undef, 0 ], [ '', 0 ], [ 'a @b', 0 ], [ 'a,@b', 0 ],
		[ '-a@b', 0 ], [ '@b', 0 ], [ 'a@', 0 ], [ 'a@b.', 0 ],
	);
};

# The domain is what follows the last "@", and it cannot be empty
subtest '_address_domain' => sub {
	prove_rows('_address_domain',
		[ 'a@B', 'b' ], [ 'a@b@c', 'c' ], [ 'a@', undef ], [ '@b', undef ], [ undef, undef ],
	);
};

# Valid = (ends in four numbers, or has ":" and no ".") and inet_pton agrees
subtest '_valid_ip' => sub {
	prove_rows('_valid_ip',
		[ '1.2.3.4', 1 ], [ '::1', 1 ], [ '::1.2.3.4', 1 ], [ '1.2.3', 0 ], [ '::1.2.3', 0 ],
		[ ':::', 0 ], [ '', 0 ], [ undef, 0 ], [ "1.2.3.4\n", 0 ],
	);
};

# Only n, q and r name a policy, so everything else gives the fallback
subtest '_policy_name and _alignment_name' => sub {
	foreach my $case ([ 'r', 'reject' ], [ ord('q'), 'quarantine' ], [ 'n', 'none' ],
		[ 0, 'fallback' ], [ undef, 'fallback' ], [ '', 'fallback' ], [ 128, 'fallback' ]) {
		my ($value, $expected) = @{$case};
		is(helper('_policy_name', $value, 'fallback'), $expected, 'policy ' . ($value // 'undef'));
	}
	is(helper('_policy_name', undef), 'none', 'no fallback means none');
	prove_rows('_alignment_name', [ 's', 's' ], [ ord('s'), 's' ], [ 'x', 'r' ], [ undef, 'r' ]);
};

# The table keys are whole numbers, so nothing else can be found in them
subtest '_spf_result and _dkim_result' => sub {
	foreach my $name (qw(_spf_result _dkim_result)) {
		prove_rows($name, [ 0, 'pass' ], [ '00', 'none' ], [ "0\n", 'none' ], [ 1, 'none' ], [ undef, 'none' ]);
	}
};

# A domain is valid labels, at most 253 long once the final dot has gone
subtest '_clean_domain' => sub {
	my $longest = join('.', ('a' x 63) x 3, 'a' x 61);
	is(length($longest), $config{'max_name'}, 'the boundary');
	prove_rows('_clean_domain',
		[ "$longest.", $longest ], [ "a$longest", undef ], [ ' A.b ', 'a.b' ],
		[ '.', undef ], [ '', undef ], [ undef, undef ],
	);
};

# A header value is good when it is not empty, does not start with "-" and has
# no control character
subtest 'report header values' => sub {
	my $reporter = $CLASS->new(':memory:');
	my %report = ('id' => 1, 'content' => 'eA==', 'recipients' => 'a@b', 'sent_recipients' => 'a@b',
		'from_addr' => 'f@b', 'filename' => 'n', 'domain' => 'd', 'report_id' => 'r');
	is_deeply([ $reporter->_deliver_report({%report}, 'unused') ], [ 1, undef ], 'all good');
	foreach my $bad (undef, '', '-x', "x\ny") {
		is_deeply([ $reporter->_deliver_report({ %report, 'filename' => $bad }, 'unused') ],
			[ 0, 'Report has an invalid header value' ], 'one premise broken');
	}
};

# Only NOERROR and NXDOMAIN are answers, and a failure always has a reason,
# even when the exception turns into an empty string
subtest 'a DNS failure always has a reason' => sub {
	{
		package Local::Mute;
		use overload '""' => sub { return '' }, 'bool' => sub { return 0 };
	}
	my $reporter = $CLASS->new(':memory:');
	my @warnings;
	local $SIG{'__WARN__'} = sub { push @warnings, @_ };
	my $mute = mock_scoped('Net::DNS::Resolver::send' => sub { die bless({}, 'Local::Mute') });
	is_deeply([ $reporter->_report_records('a.example', 'b.example') ],
		[ undef, 'DNS lookup of a.example._report._dmarc.b.example failed: no reason given' ], 'reason');
	is_deeply(\@warnings, [], 'no warnings');
};

# A saved position is trusted when the bytes before it are unchanged.  The
# hash covers the last 256, so a change just inside is seen and one just
# outside is not.
subtest 'the saved position' => sub {
	my $record = join('', "job j\n", "received $config{'noon'}\n", "ipaddr 192.0.2.1\n",
		"from example.org\n", "action 2\n");
	my $padding = 'x' x ($config{'tail'} * 2) . "\n";
	foreach my $case ([ $config{'tail'}, 1, 'inside' ], [ $config{'tail'} + 1, 0, 'outside' ]) {
		my ($back, $again, $where) = @{$case};
		my $path = "$dir/history-$where";
		my $text = "$record$padding";
		my $write = sub {
			open(my $fh, '>:raw', $path) or die "Cannot write $path: $!";
			print {$fh} $_[0];
			close($fh) or die "Cannot write $path: $!";
		};
		$write->($text);
		my $reporter = $CLASS->new(':memory:');
		is($reporter->import_history($path), 1, 'first import');
		# Rewritten in place: same file, same length, one byte differs
		substr($text, length($text) - $back, 1) = 'y';
		$write->($text);
		is($reporter->import_history($path), $again, "a change $where the hashed bytes");
	}
};

# Every domain ends in exactly one state.  A dry run records nothing.
subtest 'skipping a domain' => sub {
	my $path = "$dir/skip";
	open(my $fh, '>:raw', $path) or die "Cannot write $path: $!";
	print {$fh} "job s\nreceived $config{'noon'}\nipaddr 192.0.2.1\nfrom example.org\naction 2\n";
	close($fh) or die "Cannot write $path: $!";
	my $reporter = $CLASS->new(':memory:');
	$reporter->import_history($path);
	my %args = ('date' => $config{'day'}, 'org_name' => 'o', 'email' => 'a@receiver.example');
	my $skipped = [ { 'domain' => 'example.org', 'reason' => 'no mailto rua in DMARC record' } ];

	is_deeply($reporter->send_reports(%args, 'dry_run' => 1)->{'skipped'}, $skipped, 'dry run');
	is_deeply($reporter->send_reports(%args)->{'skipped'}, $skipped, 'so it is still there');
	is_deeply($reporter->send_reports(%args)->{'skipped'}, [], 'now recorded, so only once');
};

done_testing();
