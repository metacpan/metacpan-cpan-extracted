# RFC 7489 section 7.1: reports go to another domain only if it agrees.
use strict;
use warnings;

use File::Temp qw(tempdir);
use Net::DNS;
use Test::More;
use lib 'lib', 't/lib';
use CleanEnv;

use Mail::DMARC::Reporter;

# A resolver that answers from a table, so that no test uses the network.
# A value is a list of TXT strings, or an rcode such as SERVFAIL.
{
	package Fake::Resolver;

	sub new
	{
		my ($class, %zone) = @_;
		return bless { 'zone' => \%zone, 'asked' => [] }, $class;
	}

	sub send
	{
		my ($self, $name, $type) = @_;
		push @{$self->{'asked'}}, $name;

		my $answer = exists($self->{'zone'}{$name}) ? $self->{'zone'}{$name} : 'NXDOMAIN';
		return undef if(!ref($answer) && $answer eq 'TIMEOUT');

		my $packet = Net::DNS::Packet->new($name, $type);
		if(ref($answer)) {
			$packet->header->rcode('NOERROR');
			$packet->push('answer', Net::DNS::RR->new(qq{$name 60 IN TXT "$_"})) foreach(@$answer);
		} else {
			$packet->header->rcode($answer);
		}
		return $packet;
	}

	sub errorstring { return 'query timed out' }
}

my $dir = tempdir(CLEANUP => 1);
my $count = 0;

# Dry-run one message for example.org with the given rua and DNS answers
sub run_report
{
	my ($rua, %zone) = @_;

	my $history = "$dir/" . ++$count . '.dat';
	open(my $fh, '>', $history) or die "Cannot write $history: $!";
	print {$fh} "job a\nreceived 1798416100\nipaddr 192.0.2.1\nfrom example.org\nrua $rua\naction 2\n";
	close($fh);

	my $resolver = Fake::Resolver->new(%zone);
	my $reporter = Mail::DMARC::Reporter->new(db => ':memory:', resolver => $resolver);
	$reporter->import_history($history);
	my $result = $reporter->send_reports(
		'date' => '2026-12-28', 'org_name' => 'Example Receiver',
		'email' => 'dmarc@receiver.example', 'dry_run' => 1,
	);
	return ($result, $resolver->{'asked'});
}

sub recipients
{
	my $result = shift;
	return join(', ', map { $_->{'recipients'} } @{$result->{'previews'}});
}

my $name = 'example.org._report._dmarc.third.example';

my ($result, $asked) = run_report('mailto:a@example.org,mailto:b@reports.example.org');
is(recipients($result), 'a@example.org, b@reports.example.org', 'the domain and its subdomains need no authorization');
is_deeply($asked, [], 'and no DNS query is made');

($result, $asked) = run_report('mailto:x@third.example', $name => ['v=DMARC1']);
is(recipients($result), 'x@third.example', 'an authorized external address is used');
is_deeply($asked, [$name], 'the RFC 7489 name is queried');

($result) = run_report('mailto:x@third.example', $name => ['v=DMARC1; foo=bar']);
is(recipients($result), 'x@third.example', 'tags after the version are accepted');

($result) = run_report('mailto:x@badexample.org');
is(recipients($result), '', 'a name that only ends with the same letters is external');

foreach my $case (
	['NXDOMAIN', 'NXDOMAIN'],
	['no TXT data', []],
	['another TXT record', ['v=spf1 -all']],
	['a longer version', ['v=DMARC10']],
) {
	($result) = run_report('mailto:x@third.example', $name => $case->[1]);
	is(recipients($result), '', "$case->[0]: the address is not used");
	is($result->{'skipped'}[0]{'reason'}, 'external rua address not authorized', "$case->[0]: the domain is skipped");
}

($result) = run_report('mailto:x@third.example,mailto:a@example.org');
is(recipients($result), 'a@example.org', 'only the unauthorized address is dropped');

foreach my $rcode (qw(SERVFAIL TIMEOUT)) {
	($result) = run_report('mailto:x@third.example', $name => $rcode);
	is(scalar(@{$result->{'skipped'}}), 0, "$rcode: the domain is not marked as skipped");
	like($result->{'failed'}[0]{'error'}, qr/DNS lookup of \Q$name\E failed.*2026-12-28/, "$rcode: the failure says what to rerun");
}

($result) = run_report('mailto:x@third.example,mailto:a@example.org', $name => 'SERVFAIL');
is(recipients($result), '', 'a temporary failure holds back the whole report');

# The receiver may redirect to another address, but only at its own host
($result) = run_report('mailto:x@third.example', $name => ['v=DMARC1; rua=mailto:y@third.example']);
is(recipients($result), 'y@third.example', 'an override at the same host replaces the address');
($result) = run_report('mailto:x@third.example', $name => ['v=DMARC1; rua=mailto:y@elsewhere.example']);
is(recipients($result), '', 'an override to another host sends nothing');

done_testing();
