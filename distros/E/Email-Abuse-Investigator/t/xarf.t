#!perl -w

use strict;
use warnings;

use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempdir);
use Digest::SHA qw(sha256_hex);
use JSON::PP;
use MIME::Base64 qw(decode_base64);
use Test::Most;

use Email::Abuse::Investigator::DMARC;
use Email::Abuse::Investigator::DMARC::XARF;

my $CONF   = File::Spec->catdir(dirname(__FILE__), 'conf', 'dmarc');
my $FORGED = File::Spec->catfile($CONF, 'bandsman-forgeries.xml');

# The addresses that send my mail, as dmarc.t uses them
my $OURS = [ '67.205.23.146', '34.201.186.177' ];

my $CONTACT = 'alerts@bandsman.co.uk';

# The six DigitalOcean addresses of the 12 December report, and the two others
my @DIGITALOCEAN = qw(64.227.112.18 167.99.176.209 159.223.238.217 157.230.88.49 134.209.124.108 143.198.103.106);

sub slurp {
	my ($path) = @_;

	open(my $fh, '<:raw', $path) or die "Cannot read $path: $!";
	local $/;
	my $bytes = <$fh>;
	close($fh);

	return $bytes // '';
}

sub read_json {
	my ($path) = @_;

	return JSON::PP->new->utf8->decode(slurp($path));
}

# The report, read and grouped with the one network-touching method replaced.
# The groups come back too, so a test can pass them to xarf() and check that
# xarf() then makes no lookup of its own.
sub setup {
	my (%args) = @_;

	my $dmarc = Email::Abuse::Investigator::DMARC->new(ours => $OURS);
	$dmarc->parse_report($args{'report'} // $FORGED);

	my %map;
	foreach my $ip (@DIGITALOCEAN) {
		$map{$ip} = {
			'org'     => 'DIGITALOCEAN-157-230-0-0',
			'owner'   => 'DigitalOcean',
			'rdns'    => '1453822.cloudwaysapps.com',
			'abuse'   => 'abuse@digitalocean.com',
			'country' => 'US',
			'form'    => 'https://www.digitalocean.com/company/contact/abuse',
		};
	}
	$map{'124.243.185.192'} = {
		'org' => 'Huawei Cloud', 'abuse' => 'abuse@huawei.com', 'country' => 'SG', 'rdns' => '',
	};
	$map{'202.131.237.181'} = {
		'org' => 'Mobinet LLC', 'abuse' => '', 'country' => 'MN', 'rdns' => '',
	};

	my @groups;
	{
		no warnings 'redefine';
		local *Email::Abuse::Investigator::DMARC::_lookup_contact = sub {
			my ($self, $ip) = @_;
			return $map{$ip};
		};
		@groups = $dmarc->abuse_groups();
	}

	return ($dmarc, \@groups);
}

subtest 'new() needs the address to report from' => sub {
	throws_ok { Email::Abuse::Investigator::DMARC::XARF->new() }
		qr/contact is required/, 'no contact is refused';

	throws_ok { Email::Abuse::Investigator::DMARC::XARF->new(contact => '') }
		qr/contact is required/, 'an empty contact is refused';

	my $writer = Email::Abuse::Investigator::DMARC::XARF->new(contact => $CONTACT);
	isa_ok($writer, 'Email::Abuse::Investigator::DMARC::XARF', 'a contact is enough');
	is($writer->{name}, 'Domain owner', 'the reporter name has a default');
};

subtest 'xarf() writes one v3 file for each forging address' => sub {
	my ($dmarc, $groups) = setup();
	my $dir = tempdir(CLEANUP => 1);

	my @files = $dmarc->xarf(
		'dir'     => $dir,
		'contact' => $CONTACT,
		'format'  => 'v3',
		'groups'  => $groups,
	);

	is(scalar(@files), 8, 'the eight forging addresses give eight files');
	ok(-d File::Spec->catdir($dir, 'v3'), 'the files go in a v3 subdirectory');
	ok(-f $_, "the file $_ is there") for @files;

	my ($path) = grep { m{-64\.227\.112\.18\.xarf\.json$} } @files;
	ok($path, 'the DigitalOcean address has a file');
	like($path, qr{[/\\]v3[/\\]bandsman\.co\.uk-2026-12-12-64\.227\.112\.18\.xarf\.json$},
		'the name holds the domain, the day and the address');

	my $doc = read_json($path);

	is($doc->{Version}, '3', 'version 3');
	is($doc->{ReporterInfo}{ReporterType}, 'Org', 'the reporter is an organisation');
	is($doc->{ReporterInfo}{ReporterOrgDomain}, 'bandsman.co.uk', 'the reporter domain');
	is($doc->{ReporterInfo}{ReporterOrgEmail}, $CONTACT, 'the reporter address');
	is($doc->{ReporterInfo}{ReporterContactEmail}, $CONTACT, 'the contact address');
	ok($doc->{Disclosure}, 'the report is disclosed to the receiver');

	is($doc->{Report}{ReportClass}, 'Activity', 'the report class');
	is($doc->{Report}{ReportType}, 'Spam', 'the report type');
	is($doc->{Report}{ReportSubType}, 'Forgery', 'the report subtype');
	is($doc->{Report}{SourceIp}, '64.227.112.18', 'the address that sent the forgery');
	is($doc->{Report}{SourcePort}, 25, 'the port');
	is($doc->{Report}{Date}, '2026-12-12T00:00:00Z', 'the day of the report');
	is($doc->{Report}{SmtpMailFromAddress}, 'forged@bandsman.co.uk', 'the forged header From');

	like($doc->{Report}{ReporterNotes}, qr/6 message\(s\) from 64\.227\.112\.18/,
		'the notes hold the message count and the address');
	like($doc->{Report}{ReporterNotes}, qr/Google DMARC report \S+ covers /,
		'the notes name the reporter as Google, not Google.com');
	unlike($doc->{Report}{ReporterNotes}, qr/Google\.com/,
		'and never as a domain name');
	like($doc->{Report}{ReporterNotes}, qr/bandsman\.co\.uk sends mail only from 67\.205\.23\.146 and 34\.201\.186\.177/,
		'the notes say which addresses are mine');
	like($doc->{Report}{ReporterNotes}, qr/does not record the envelope sender/,
		'the notes do not claim an envelope sender');

	is(scalar(@{ $doc->{Report}{Samples} }), 1, 'one sample');
	my $sample = $doc->{Report}{Samples}[0];
	is($sample->{ContentType}, 'application/xml', 'the report is XML');
	ok($sample->{Base64Encoded}, 'the report is base64 encoded');
	is(decode_base64($sample->{Payload}), slurp($FORGED),
		'the evidence is the report file, byte for byte');
	like($sample->{Description}, qr/SHA-256 [0-9a-f]{64}, \d+ bytes\.$/,
		'version 3 has no hash field, so the hash and size are in the description');
	like($sample->{Description}, qr/\AGoogle DMARC aggregate report for bandsman\.co\.uk, /,
		'the sample names the reporter as Google, not Google.com');
};

subtest 'xarf() writes v4 files with a hash next to the evidence' => sub {
	my ($dmarc, $groups) = setup();
	my $dir = tempdir(CLEANUP => 1);

	my @files = $dmarc->xarf(
		'dir'     => $dir,
		'contact' => $CONTACT,
		'format'  => 'v4',
		'groups'  => $groups,
	);

	is(scalar(@files), 8, 'eight files');
	ok(-d File::Spec->catdir($dir, 'v4'), 'the files go in a v4 subdirectory');
	ok(!-d File::Spec->catdir($dir, 'v3'), 'and no v3 directory is made');

	my ($path) = grep { m{-64\.227\.112\.18\.xarf\.json$} } @files;
	my $doc = read_json($path);

	is($doc->{xarf_version}, '4.2.0', 'the current version');
	like($doc->{report_id}, qr/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/,
		'the report id has the shape of a UUID');
	is($doc->{source_identifier}, '64.227.112.18', 'the address that sent the forgery');
	is($doc->{source_port}, 25, 'the port');
	is($doc->{category}, 'messaging', 'the category');
	is($doc->{type}, 'spam', 'the type');
	is($doc->{protocol}, 'smtp', 'the protocol');
	is($doc->{smtp_from}, 'forged@bandsman.co.uk', 'the forged header From');
	is($doc->{reporter}{contact}, $CONTACT, 'who reports');
	is($doc->{sender}{contact}, $CONTACT, 'and who sends the report');

	like($doc->{description}, qr/6 message\(s\) from 64\.227\.112\.18/, 'the description');
	like($doc->{description}, qr/Google DMARC report \S+ covers /,
		'the description names the reporter as Google, not Google.com');

	is(scalar(@{ $doc->{evidence} }), 1, 'one piece of evidence');
	my $evidence = $doc->{evidence}[0];
	my $bytes = slurp($FORGED);
	is($evidence->{content_type}, 'application/xml', 'the report is XML');
	is($evidence->{size}, length($bytes), 'the size of the report in bytes');
	is($evidence->{hash}, 'sha256:' . sha256_hex($bytes), 'the SHA-256 of the report');
	is(decode_base64($evidence->{payload}), $bytes, 'and the report itself, byte for byte');

	is_deeply([ sort @{ $doc->{tags} } ],
		[ 'abuse:email_forgery', 'dmarc:dkim_fail', 'dmarc:spf_fail',
			'protocol:smtp', 'reporter:google_com' ],
		'the tags name the kind of abuse and the reporter');
};

subtest 'the same report written twice gives the same bytes' => sub {
	my ($dmarc, $groups) = setup();
	my $first  = tempdir(CLEANUP => 1);
	my $second = tempdir(CLEANUP => 1);

	$dmarc->xarf('dir' => $first,  'contact' => $CONTACT, 'format' => 'v4', 'groups' => $groups);
	$dmarc->xarf('dir' => $second, 'contact' => $CONTACT, 'format' => 'v4', 'groups' => $groups);

	my $name = 'bandsman.co.uk-2026-12-12-64.227.112.18.xarf.json';
	my $one = File::Spec->catfile($first, 'v4', $name);
	my $two = File::Spec->catfile($second, 'v4', $name);

	ok(-f $one && -f $two, 'both runs wrote the file');
	is(slurp($one), slurp($two), 'with the same content, so a second run is not a second incident');
};

subtest 'xarf() makes no lookup when it is given the groups' => sub {
	my ($dmarc, $groups) = setup();
	my $dir = tempdir(CLEANUP => 1);

	my @asked;
	{
		no warnings 'redefine';
		local *Email::Abuse::Investigator::DMARC::_lookup_contact = sub {
			my ($self, $ip) = @_;
			push @asked, $ip;
			return;
		};
		$dmarc->xarf('dir' => $dir, 'contact' => $CONTACT, 'format' => 'v3', 'groups' => $groups);
	}

	is(scalar(@asked), 0, 'the groups from an earlier call are used as they are');
};

subtest 'a group with no abuse contact still writes its files' => sub {
	my ($dmarc, $groups) = setup();
	my $dir = tempdir(CLEANUP => 1);

	my @files = $dmarc->xarf('dir' => $dir, 'contact' => $CONTACT, 'format' => 'v3', 'groups' => $groups);

	my ($path) = grep { m{-202\.131\.237\.181\.xarf\.json$} } @files;
	ok($path, 'the address with no contact has a file');
	my $doc = read_json($path);
	is($doc->{Report}{SourceIp}, '202.131.237.181', 'with its own address');
	like($doc->{Report}{ReporterNotes}, qr/5 message\(s\)/, 'and its own count');
};

subtest 'a record read from text has no file to embed' => sub {
	my $xml = <<'XML';
<?xml version="1.0"?>
<feedback>
	<report_metadata>
		<org_name>example.org</org_name>
		<report_id>inline-1</report_id>
		<date_range><begin>1797033600</begin><end>1797119999</end></date_range>
	</report_metadata>
	<policy_published>
		<domain>example.org</domain>
		<p>quarantine</p>
	</policy_published>
	<record>
		<row>
			<source_ip>192.0.2.10</source_ip>
			<count>2</count>
			<policy_evaluated>
				<disposition>quarantine</disposition>
				<dkim>fail</dkim>
				<spf>fail</spf>
			</policy_evaluated>
		</row>
		<identifiers><header_from>example.org</header_from></identifiers>
	</record>
</feedback>
XML

	my $dmarc = Email::Abuse::Investigator::DMARC->new(ours => $OURS);
	$dmarc->parse_report($xml);

	my @groups;
	{
		no warnings 'redefine';
		local *Email::Abuse::Investigator::DMARC::_lookup_contact = sub {
			return { 'org' => 'Example Hosting', 'abuse' => 'abuse@example.com' };
		};
		@groups = $dmarc->abuse_groups();
	}

	my $dir = tempdir(CLEANUP => 1);
	my @files = $dmarc->xarf('dir' => $dir, 'contact' => $CONTACT, 'format' => 'v4', 'groups' => \@groups);

	is(scalar(@files), 1, 'one file');
	my $doc = read_json($files[0]);
	is_deeply($doc->{evidence}, [], 'with no evidence, because there is no file to copy');
	is($doc->{source_identifier}, '192.0.2.10', 'but it still says which address it is about');
	like($files[0], qr{example\.org-2026-12-12-192\.0\.2\.10\.xarf\.json$},
		'and the file is named after the report domain');
};

subtest 'the reporter name loses only the public suffix' => sub {
	my $writer = Email::Abuse::Investigator::DMARC::XARF->new(contact => $CONTACT);

	is($writer->_reporter_name('google.com'), 'Google', 'a plain domain');
	is($writer->_reporter_name('yahoo.com'), 'Yahoo', 'and another one');
	is($writer->_reporter_name('example.co.uk'), 'Example', 'a two-part public suffix');
	is($writer->_reporter_name('mail.example.org'), 'Mail.example',
		'an inner label is kept');
	is($writer->_reporter_name('Google LLC'), 'Google LLC', 'a name with a space is left alone');
	is($writer->_reporter_name(''), 'The reporter', 'an empty reporter has a fallback');
};

subtest 'xarf() refuses what it cannot write' => sub {
	my ($dmarc, $groups) = setup();
	my $dir = tempdir(CLEANUP => 1);

	throws_ok { $dmarc->xarf('contact' => $CONTACT, 'groups' => $groups) }
		qr/needs a directory/, 'no directory is refused';

	throws_ok { $dmarc->xarf('dir' => $dir, 'groups' => $groups) }
		qr/address to report from/, 'no contact is refused';

	throws_ok { $dmarc->xarf('dir' => $dir, 'contact' => $CONTACT, 'format' => 'v5', 'groups' => $groups) }
		qr/does not know the format 'v5'/, 'an unknown format is refused';

	ok(!-d File::Spec->catdir($dir, 'v5'), 'and nothing is written for it');
};

done_testing();
