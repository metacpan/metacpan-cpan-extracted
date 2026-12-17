#!/usr/bin/env perl

# Regression tests for behaviour that a wrong report would depend on: the
# evidence says what it is, file names are safe, messages are distinct, and
# registry mailboxes are never contacts.  No network calls.

use strict;
use warnings;

use File::Basename qw(basename dirname);
use File::Spec;
use File::Temp qw(tempdir);
use Test::Most;

use Email::Abuse::Investigator;
use Email::Abuse::Investigator::DMARC;
use Email::Abuse::Investigator::Sender;
use Email::Abuse::Investigator::Whois;

{
	package Local::DMARC;
	our @ISA = ('Email::Abuse::Investigator::DMARC');
	sub _lookup_contact { return { 'abuse' => 'abuse@example.net', 'org' => 'Example' } }
}

# One aggregate report with a single forgery
sub report {
	my ($domain, $ip, $id) = @_;

	return "<feedback><report_metadata><org_name>example</org_name><report_id>$id</report_id>"
		. '<date_range><begin>86400</begin><end>172799</end></date_range></report_metadata>'
		. "<policy_published><domain>$domain</domain></policy_published><record><row>"
		. "<source_ip>$ip</source_ip><count>2</count><policy_evaluated><dkim>fail</dkim>"
		. '<spf>fail</spf></policy_evaluated></row></record></feedback>';
}

sub reader {
	return Local::DMARC->new('ours' => [ '192.0.2.1' ]);
}

sub slurp {
	my $path = shift;

	open(my $fh, '<', $path) or die "$path: $!";
	local $/;
	return <$fh>;
}

subtest 'compressed evidence is labelled with what it is' => sub {
	plan(skip_all => 'IO::Compress::Gzip is not installed')
		unless eval { require IO::Compress::Gzip; 1 };

	my $dir = tempdir(CLEANUP => 1);
	my $xml = report('example.org', '192.0.2.10', 'r1');
	my $file = File::Spec->catfile($dir, 'r.xml.gz');
	IO::Compress::Gzip::gzip(\$xml => $file) or die 'gzip failed';

	my ($v3) = reader()->parse_report($file)->xarf('dir' => $dir, 'contact' => 'a@example.org');
	like(slurp($v3), qr{"ContentType"\s*:\s*"application/gzip"}, 'v3');

	my ($v4) = reader()->parse_report($file)->xarf('dir' => $dir, 'contact' => 'a@example.org', 'format' => 'v4');
	like(slurp($v4), qr{"content_type"\s*:\s*"application/gzip"}, 'v4');
};

subtest 'a file name stays inside the output directory' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my ($path) = reader()->parse_report(report('a/../../../b', '2001:db8::1', 'r1'))
		->xarf('dir' => $dir, 'contact' => 'a@example.org');

	is(dirname($path), File::Spec->catdir($dir, 'v3'), 'written where asked');
	unlike(basename($path), qr{[/\\:]|\.\.}, 'no separator, colon or parent directory');
};

subtest 'an address that forged two domains gives one report for each' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $dmarc = reader()
		->parse_report(report('one.example', '192.0.2.10', 'r1'))
		->parse_report(report('two.example', '192.0.2.10', 'r2'));

	my @files = $dmarc->xarf('dir' => $dir, 'contact' => 'a@example.org');

	is(scalar(@files), 2, 'two reports');
	like(slurp($files[0]), qr/It shows 2 message\(s\)/, 'the count is for that domain alone');
	unlike(slurp($files[0]), qr/two\.example/, 'the other domain is not mixed in');
};

subtest 'messages built in the same second are distinct' => sub {
	my $sender = Email::Abuse::Investigator::Sender->new('from' => 'a@example.org');
	my @messages = map { $sender->build('to' => 'b@example.net', 'subject' => 's', 'parts' => []) } 1 .. 2;

	my @ids = map { /^Message-ID: (\S+)/m } @messages;
	isnt($ids[0], $ids[1], 'Message-ID');

	my @boundaries = map { /boundary="([^"]+)"/ } @messages;
	isnt($boundaries[0], $boundaries[1], 'boundary');
};

subtest 'the timeout reaches the lookup' => sub {
	my $seen;
	no warnings 'redefine';
	local *Email::Abuse::Investigator::Whois::lookup_ip = sub {
		$seen = $_[0]->{'timeout'};
		return { 'rdns' => '', 'org' => '', 'abuse' => '', 'country' => '' };
	};

	Email::Abuse::Investigator::DMARC->new('ours' => [ '192.0.2.1' ], 'timeout' => 3)
		->parse_report(report('example.org', '192.0.2.10', 'r1'))
		->abuse_groups();

	is($seen, 3, 'timeout => 3');
};

subtest 'a zip is limited by what all of its entries unpack to' => sub {
	plan(skip_all => 'IO::Compress::Zip is not installed')
		unless eval { require IO::Compress::Zip; 1 };

	my $dir = tempdir(CLEANUP => 1);
	my $file = File::Spec->catfile($dir, 'r.zip');
	my $big = 'x' x (3 * 1024 * 1024);

	my $zip = IO::Compress::Zip->new($file, 'Name' => 'one') or die 'zip failed';
	$zip->print($big);
	$zip->newStream('Name' => 'two');
	$zip->print($big);
	$zip->close();

	throws_ok { reader()->parse_report($file) } qr/too large after it is unpacked/, 'refused';
};

subtest 'is_referral_address()' => sub {
	my $analyser = Email::Abuse::Investigator->new();

	ok($analyser->is_referral_address($_), $_)
		foreach('abuse@ripe.net', 'x@whois.arin.net', 'no-email@example.com');
	ok(!$analyser->is_referral_address($_), 'not a referral: ' . ($_ // 'undef'))
		foreach(undef, '', 'ripe.net', 'abuse@example.com', 'abuse@ripe.net.example.com');
};

done_testing();
