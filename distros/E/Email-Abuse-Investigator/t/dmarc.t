#!perl -w

use strict;
use warnings;

use File::Basename qw(dirname);
use File::Spec;
use File::Temp qw(tempdir);
use Test::Most;

use Email::Abuse::Investigator::DMARC;

my $CONF = File::Spec->catdir(dirname(__FILE__), 'conf', 'dmarc');
my $GOOGLE = File::Spec->catfile($CONF, 'google-clean.xml');
my $YAHOO  = File::Spec->catfile($CONF, 'yahoo-no-sp.xml');
my $FORGED = File::Spec->catfile($CONF, 'bandsman-forgeries.xml');

# The addresses that send my mail, as every test uses them
my $OURS = [ '67.205.23.146', '34.201.186.177' ];

sub new_reader {
	return Email::Abuse::Investigator::DMARC->new(ours => $OURS);
}

subtest 'new() needs the addresses that send my mail' => sub {
	throws_ok { Email::Abuse::Investigator::DMARC->new() }
		qr/ours is required/, 'no ours list is refused';

	throws_ok { Email::Abuse::Investigator::DMARC->new(ours => []) }
		qr/ours/, 'an empty ours list is refused';

	throws_ok { Email::Abuse::Investigator::DMARC->new(ours => ['']) }
		qr/empty address/, 'an empty address in ours is refused';

	throws_ok { Email::Abuse::Investigator::DMARC->new(ours => '67.205.23.146') }
		qr/ours/, 'a plain string is not a list of addresses';

	lives_ok { Email::Abuse::Investigator::DMARC->new(ours => $OURS) }
		'a list of addresses is accepted';
};

subtest 'records() is empty before any report is read' => sub {
	my $dmarc = new_reader();
	my @records = $dmarc->records();
	is(scalar(@records), 0, 'no records yet');
};

subtest 'a clean Google report' => sub {
	my $dmarc = new_reader();
	my $returned = $dmarc->parse_report($GOOGLE);
	isa_ok($returned, 'Email::Abuse::Investigator::DMARC', 'parse_report() returns the object');

	my @records = $dmarc->records();
	is(scalar(@records), 1, 'one record');

	my $r = $records[0];
	is($r->{reporter},      'google.com',                      'reporter is the org name');
	is($r->{report_id},     '11100551123767421366',            'report id');
	is($r->{domain},        'concert-bands.co.uk',             'the domain the report is about');
	is($r->{begin},         1796860800,                        'period start');
	is($r->{end},           1796947199,                        'period end');
	is($r->{source_ip},     '67.205.23.146',                   'the sending address');
	is($r->{count},         1,                                 'message count');
	is($r->{disposition},   'none',                            'the policy filed it nowhere');
	is($r->{dkim},          'pass',                            'DKIM passed');
	is($r->{spf},           'pass',                            'SPF passed');
	is($r->{header_from},   'concert-bands.co.uk',             'the From domain');
	like($r->{source_file}, qr/google-clean\.xml\z/,           'the file it came from');

	is_deeply(
		$r->{policy},
		{
			'p'     => 'quarantine',
			'sp'    => 'quarantine',
			'pct'   => 100,
			'adkim' => 'r',
			'aspf'  => 'r',
		},
		'the published policy, with every tag'
	);

	is_deeply(
		$r->{dkim_auth},
		[ { 'domain' => 'concert-bands.co.uk', 'selector' => '202611', 'result' => 'pass' } ],
		'the DKIM result names the selector'
	);

	is_deeply(
		$r->{spf_auth},
		[ { 'domain' => 'concert-bands.co.uk', 'result' => 'pass' } ],
		'the SPF result'
	);
};

subtest 'a Yahoo report with no sp tag' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report($YAHOO);

	my @records = $dmarc->records();
	is(scalar(@records), 1, 'one record');

	my $r = $records[0];
	is($r->{reporter},  'Yahoo',                       'the reporter is Yahoo');
	is($r->{report_id}, '1797033600.71727536185683985002733593318583660565', 'report id');
	is($r->{domain},    'concert-bands.co.uk',         'the domain');
	is($r->{source_ip}, '67.205.23.146',               'the sending address');
	is($r->{dkim},      'pass',                        'DKIM passed');
	is($r->{spf},       'pass',                        'SPF passed');

	is($r->{policy}{'p'},   'quarantine', 'p is published');
	is($r->{policy}{'pct'}, 100,          'pct is published');
	is($r->{policy}{'sp'},  '',           'the missing sp tag is an empty string, not undef');
	is($r->{policy}{'adkim'}, 'r',        'adkim is published');
	is($r->{policy}{'aspf'},  'r',        'aspf is published');

	is(scalar(keys(%{ $r->{policy} })), 5,
		'the missing tag is still a key, so callers never test for existence');
};

subtest 'the 12 December report with 8 forgeries' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report($FORGED);

	my @records = $dmarc->records();
	is(scalar(@records), 8, 'eight records');

	my @expected = (
		[ '157.230.88.49',    3 ],
		[ '64.227.112.18',    6 ],
		[ '167.99.176.209',   5 ],
		[ '124.243.185.192', 11 ],
		[ '134.209.124.108',  3 ],
		[ '143.198.103.106',  1 ],
		[ '159.223.238.217',  5 ],
		[ '202.131.237.181',  5 ],
	);

	my $total = 0;
	for my $i (0 .. $#expected) {
		my ($ip, $count) = @{ $expected[$i] };
		is($records[$i]{source_ip}, $ip, "record $i is from $ip");
		is($records[$i]{count}, $count, "record $i holds $count messages");
		is($records[$i]{dkim}, 'fail', "record $i failed DKIM");
		is($records[$i]{spf},  'fail', "record $i failed SPF");
		is($records[$i]{disposition}, 'quarantine', "record $i was quarantined");
		is($records[$i]{header_from}, 'bandsman.co.uk', "record $i claims to be from bandsman.co.uk");
		is_deeply($records[$i]{dkim_auth}, [], "record $i has no DKIM result");
		is_deeply(
			$records[$i]{spf_auth},
			[ { 'domain' => 'bandsman.co.uk', 'result' => 'softfail' } ],
			"record $i saw SPF softfail"
		);
		$total += $records[$i]{count};
	}

	is($total, 39, 'the records add up to 39 messages');

	is($records[0]{reporter},  'google.com',               'the reporter');
	is($records[0]{report_id}, '13379040774448370744',     'the report id');
	is($records[0]{domain},    'bandsman.co.uk',           'the domain');
	is($records[0]{begin},     1797033600,                 'period start');
	is($records[0]{end},       1797119999,                 'period end');
	is($records[0]{policy}{'sp'}, 'quarantine',            'the sp tag is published here');
};

subtest 'XML text and a scalar reference read the same as a file' => sub {
	my $xml = do {
		open(my $fh, '<', $GOOGLE);
		local $/;
		<$fh>;
	};

	my $from_text = new_reader();
	$from_text->parse_report($xml);

	my $from_ref = new_reader();
	my $ref = \$xml;
	$from_ref->parse_report($ref);

	my @text_records = $from_text->records();
	my @ref_records  = $from_ref->records();

	is(scalar(@text_records), 1, 'the text gave one record');
	is_deeply(
		[ sort keys(%{ $text_records[0] }) ],
		[ sort keys(%{ $ref_records[0] }) ],
		'both forms give the same keys'
	);
	is($ref_records[0]{source_ip}, $text_records[0]{source_ip}, 'and the same address');
	is($ref_records[0]{count},     $text_records[0]{count},     'and the same count');
	is($ref_records[0]{source_file}, '', 'text has no file name');
};

subtest 'two reports are kept in the order they were read' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report($GOOGLE)->parse_report($YAHOO);

	my @records = $dmarc->records();
	is(scalar(@records), 2, 'both reports are kept');
	is($records[0]{reporter}, 'google.com', 'the first report comes first');
	is($records[1]{reporter}, 'Yahoo',      'the second report comes after it');
	like($records[0]{source_file}, qr/google-clean\.xml\z/, 'the first file is named');
	like($records[1]{source_file}, qr/yahoo-no-sp\.xml\z/,   'the second file is named');
};

subtest 'a gzipped or a zipped report is read' => sub {
	# The error variables below are each named once, which is enough.
	no warnings 'once';

	my $dir = tempdir(CLEANUP => 1);

	my $xml;
	{
		open(my $fh, '<', $FORGED) or die "Cannot read $FORGED: $!";
		local $/;
		$xml = <$fh>;
		close($fh);
	}

	require IO::Compress::Gzip;
	my $gz = File::Spec->catfile($dir, 'report.xml.gz');
	IO::Compress::Gzip::gzip(\$xml => $gz)
		or die "Cannot write $gz: $IO::Compress::Gzip::GzipError";

	my $dmarc = new_reader();
	$dmarc->parse_report($gz);
	my @records = $dmarc->records();
	is(scalar(@records), 8, 'a gzipped report gives the same eight records');
	like($records[0]{source_file}, qr/report\.xml\.gz\z/, 'and names the file it came from');

	# A zip may hold files beside the report.  The entry named *.xml is the
	# report, whatever order the zipper used.
	require IO::Compress::Zip;
	my $zip = File::Spec->catfile($dir, 'report.zip');
	my $writer = IO::Compress::Zip->new($zip)
		or die "Cannot write $zip: $IO::Compress::Zip::ZipError";
	$writer->newStream('Name' => 'notes.txt')
		or die "Cannot add notes.txt to $zip: $IO::Compress::Zip::ZipError";
	print {$writer} "These are not the report.\n";
	$writer->newStream('Name' => 'report.xml')
		or die "Cannot add report.xml to $zip: $IO::Compress::Zip::ZipError";
	print {$writer} $xml;
	$writer->close or die "Cannot close $zip: $IO::Compress::Zip::ZipError";

	my $from_zip = new_reader();
	$from_zip->parse_report($zip);
	is(scalar($from_zip->records()), 8, 'a zipped report is read from its XML entry');

	# A gzip file that was cut short is refused, and says so.
	my $damaged = File::Spec->catfile($dir, 'damaged.xml.gz');
	my $bytes = '';
	{
		open(my $in, '<:raw', $gz) or die "Cannot read $gz: $!";
		local $/;
		$bytes = <$in>;
		close($in);
		open(my $out, '>:raw', $damaged) or die "Cannot write $damaged: $!";
		print {$out} substr($bytes, 0, int(length($bytes) / 2));
		close($out);
	}
	throws_ok { new_reader()->parse_report($damaged) }
		qr/Cannot read .*damaged\.xml\.gz/, 'a truncated gzip file is refused';
};

subtest 'it refuses what is not a report' => sub {
	my $dmarc = new_reader();

	throws_ok { $dmarc->parse_report() }
		qr/needs a file name or XML text/, 'no argument';

	throws_ok { $dmarc->parse_report('a.example,1,2,3') }
		qr/Cannot read/, 'a name that is not a file';

	throws_ok { $dmarc->parse_report(File::Spec->catdir($CONF)) }
		qr/not a plain file/, 'a directory';

	throws_ok { $dmarc->parse_report({ 'xml' => 1 }) }
		qr/needs a file name or XML text/, 'a hashref that names no source';

	throws_ok { $dmarc->parse_report(sub { }) }
		qr/another kind of reference/, 'a code reference';

	throws_ok { $dmarc->parse_report("col1,col2\n1,2\n") }
		qr/not a DMARC report/, 'CSV is not a report';

	throws_ok { $dmarc->parse_report('<html><body>hi</body></html>') }
		qr/not a DMARC report/, 'HTML is not a report';

	throws_ok { $dmarc->parse_report('<feedback><record>') }
		qr/not a DMARC report/, 'broken XML is not a report';

	is(scalar($dmarc->records()), 0, 'a refused report adds no records');
};

subtest 'a report with no records is accepted' => sub {
	my $xml = <<'XML';
<?xml version="1.0"?>
<feedback>
	<report_metadata>
		<org_name>example.org</org_name>
		<report_id>empty-1</report_id>
	</report_metadata>
	<policy_published>
		<domain>example.org</domain>
		<p>none</p>
	</policy_published>
</feedback>
XML

	my $dmarc = new_reader();
	lives_ok { $dmarc->parse_report($xml) } 'a quiet report is not an error';
	is(scalar($dmarc->records()), 0, 'it holds no records');
};

# A small report with the given records, so a rule can be tested alone.
# Each record is [ source_ip, count, dkim, spf ].  An empty source_ip leaves
# the element out, as a broken reporter might.
sub make_report {
	my (%args) = @_;

	my $records = '';
	foreach my $r (@{ $args{'records'} }) {
		my ($ip, $count, $dkim, $spf) = @{ $r };
		my $source = length($ip) ? "\t\t\t<source_ip>$ip</source_ip>\n" : '';
		$records .= <<"REC";
	<record>
		<row>
$source			<count>$count</count>
			<policy_evaluated>
				<disposition>quarantine</disposition>
				<dkim>$dkim</dkim>
				<spf>$spf</spf>
			</policy_evaluated>
		</row>
		<identifiers>
			<header_from>example.org</header_from>
		</identifiers>
	</record>
REC
	}

	return <<"XML";
<?xml version="1.0"?>
<feedback>
	<report_metadata>
		<org_name>example.org</org_name>
		<report_id>test-1</report_id>
	</report_metadata>
	<policy_published>
		<domain>example.org</domain>
		<p>quarantine</p>
	</policy_published>
$records</feedback>
XML
}

subtest 'a known sender is mine, not a forgery' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report($GOOGLE);

	my @records = $dmarc->records();
	is($dmarc->classification($records[0]), 'ours', 'the address is in ours and passed');

	is(scalar($dmarc->forgeries()),       0, 'no forgery');
	is(scalar($dmarc->unknown_senders()), 0, 'no unknown sender');
	is(scalar($dmarc->own_failures()),    0, 'no failure of my own');
};

subtest 'an unknown sender that passed DMARC is not a forgery' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report(make_report(records => [ [ '91.198.174.20', 4, 'pass', 'pass' ] ]));

	my @records = $dmarc->records();
	is($dmarc->classification($records[0]), 'unknown',
		'an address that is not mine but passes is unknown, not a forgery');

	is(scalar($dmarc->forgeries()), 0, 'it is not in forgeries()');

	my @look = $dmarc->unknown_senders();
	is(scalar(@look), 1, 'it is in unknown_senders()');
	is($look[0]{source_ip}, '91.198.174.20', 'and it is the right address');
	is(scalar($dmarc->own_failures()), 0, 'and it is not one of my failures');
};

subtest 'one of my own addresses that failed is a fault, not a forgery' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report(make_report(records => [ [ '34.201.186.177', 2, 'fail', 'fail' ] ]));

	my @records = $dmarc->records();
	is($dmarc->classification($records[0]), 'own_failure',
		'my own address that failed is my failure');

	is(scalar($dmarc->forgeries()),    0, 'my own mail is never a forgery');
	is(scalar($dmarc->unknown_senders()), 0, 'and it is not unknown either');

	my @broken = $dmarc->own_failures();
	is(scalar(@broken), 1, 'it is in own_failures()');
	is($broken[0]{source_ip}, '34.201.186.177', 'and it is the right address');
};

subtest 'the 12 December report: every record is a forgery' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report($FORGED);

	my @bad = $dmarc->forgeries();
	is(scalar(@bad), 8, 'eight records, eight forgeries');

	my $total = 0;
	foreach my $r (@bad) {
		is($dmarc->classification($r), 'forgery', "$r->{source_ip} is a forgery");
		$total += $r->{count};
	}
	is($total, 39, 'the forgeries hold 39 messages');

	is(scalar($dmarc->unknown_senders()), 0, 'nothing unknown');
	is(scalar($dmarc->own_failures()),    0, 'nothing of mine failed');
};

subtest 'all four kinds in one report' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report(make_report(records => [
		[ '67.205.23.146',   1, 'pass', 'pass' ],  # ours
		[ '34.201.186.177',  2, 'fail', 'fail' ],  # our failure
		[ '91.198.174.20',   3, 'pass', 'fail' ],  # unknown, SPF passed
		[ '64.227.112.18',   4, 'fail', 'fail' ],  # forgery
	]));

	is(scalar(my @records = $dmarc->records()), 4, 'four records');

	is($dmarc->classification($records[0]), 'ours',        'mine, sent properly');
	is($dmarc->classification($records[1]), 'own_failure', 'mine, sent badly');
	is($dmarc->classification($records[2]), 'unknown',     'not mine, but it passed');
	is($dmarc->classification($records[3]), 'forgery',     'not mine, and it failed');

	my @bad = $dmarc->forgeries();
	is(scalar(@bad), 1, 'one forgery');
	is($bad[0]{source_ip}, '64.227.112.18', 'the forgery is the failing stranger');
	is($bad[0]{count}, 4, 'with its message count');

	is(scalar($dmarc->unknown_senders()), 1, 'one unknown sender');
	is(scalar($dmarc->own_failures()), 1, 'one failure of mine');
};

subtest 'DMARC passes when either check passes' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report(make_report(records => [
		[ '91.198.174.20', 1, 'pass', 'fail' ],
		[ '91.198.174.21', 1, 'fail', 'pass' ],
	]));

	is(scalar($dmarc->forgeries()), 0, 'DKIM passing alone is enough');
	is(scalar($dmarc->unknown_senders()), 2, 'both are unknown senders');
};

subtest 'the address match is exact, not a prefix' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report(make_report(records => [ [ '167.205.23.146', 1, 'fail', 'fail' ] ]));

	my @bad = $dmarc->forgeries();
	is(scalar(@bad), 1, 'an address that only looks like mine is a forgery');
	is($bad[0]{source_ip}, '167.205.23.146', 'the address is the stranger, not mine');
};

subtest 'a record with no source address cannot be a forgery' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report(make_report(records => [ [ '', 1, 'fail', 'fail' ] ]));

	my @records = $dmarc->records();
	is($dmarc->classification($records[0]), 'unknown',
		'a record with no address is unknown: there is nobody to report');
	is(scalar($dmarc->forgeries()), 0, 'it is not a forgery');
};

subtest 'classification() refuses what is not a record' => sub {
	my $dmarc = new_reader();

	throws_ok { $dmarc->classification() }
		qr/needs one record/, 'nothing at all';

	throws_ok { $dmarc->classification('64.227.112.18') }
		qr/needs one record/, 'a plain address, not a record';
};

# Run $code with the one network-touching method replaced by a table lookup,
# so grouping can be tested without a network.
sub with_lookup {
	my ($map, $code) = @_;

	local *Email::Abuse::Investigator::DMARC::_lookup_contact = sub {
		my ($self, $ip) = @_;
		return $map->{$ip};
	};

	return $code->();
}

my %DIGITALOCEAN = (
	'org'     => 'DigitalOcean, LLC',
	'rdns'    => '1453822.cloudwaysapps.com',
	'abuse'   => 'abuse@digitalocean.com',
	'country' => 'US',
	'form'    => 'https://www.digitalocean.com/company/contact/abuse',
	'note'    => 'Cloud host -- use the web form',
);

subtest 'six DigitalOcean addresses become one group' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report($FORGED);

	my %map;
	foreach my $ip (qw(64.227.112.18 167.99.176.209 159.223.238.217 157.230.88.49 134.209.124.108 143.198.103.106)) {
		$map{$ip} = { %DIGITALOCEAN };
	}
	$map{'124.243.185.192'} = {
		'org' => 'Huawei Cloud', 'abuse' => 'abuse@huawei.com', 'country' => 'SG', 'rdns' => '',
	};
	$map{'202.131.237.181'} = {
		'org' => 'Mobinet LLC', 'abuse' => '', 'country' => 'MN', 'rdns' => '',
	};

	my @groups = with_lookup(\%map, sub { $dmarc->abuse_groups() });

	is(scalar(@groups), 3, 'eight forgeries become three groups');

	my $do = $groups[0];
	is($do->{contact}, 'abuse@digitalocean.com', 'the DigitalOcean group goes to one address');
	is(scalar(@{ $do->{ips} }), 6, 'it holds six addresses, not six groups');
	is($do->{total}, 23, 'and 23 messages');
	is($do->{form_first}, 1, 'the owner wants the web form');
	like($do->{form}, qr/digitalocean\.com/, 'the form is named');
	is($do->{org}, 'DigitalOcean, LLC', 'the owner is named');

	my @ips = map { $_->{ip} } @{ $do->{ips} };
	is_deeply(
		\@ips,
		[ qw(157.230.88.49 64.227.112.18 167.99.176.209 134.209.124.108 143.198.103.106 159.223.238.217) ],
		'the addresses are in the order they were read'
	);
	is($do->{ips}[1]{count}, 6, 'each address keeps its own count');

	is($groups[1]{contact}, 'abuse@huawei.com', 'a second owner is a second group');
	is($groups[1]{total}, 11, 'with its own total');
	is($groups[1]{form_first}, 0, 'and no form is needed');

	is($groups[2]{contact}, '', 'the owner with no abuse address has an empty contact');
	is($groups[2]{total}, 5, 'and its messages are still counted');

	my $grand = 0;
	$grand += $_->{total} for @groups;
	is($grand, 39, 'every forged message is in exactly one group');
};

subtest 'a group is named by the provider table, and each address keeps the WHOIS name' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report(make_report(records => [
		[ '157.230.88.49', 4, 'fail', 'fail' ],
		[ '64.227.112.18', 2, 'fail', 'fail' ],
	]));

	# What the lookup returns for a DigitalOcean address: the network name,
	# and the company name that the provider table knows.
	my %map = map {
		$_ => {
			'org'   => 'DIGITALOCEAN-157-230-0-0',
			'owner' => 'DigitalOcean',
			'abuse' => 'abuse@digitalocean.com',
		}
	} qw(157.230.88.49 64.227.112.18);

	my @groups = with_lookup(\%map, sub { $dmarc->abuse_groups() });

	is(scalar(@groups), 1, 'one group, because the contact is shared');
	is($groups[0]{org}, 'DigitalOcean', 'the group takes the provider table name');
	is(scalar(@{ $groups[0]{ips} }), 2, 'both addresses are listed');
	is($groups[0]{ips}[0]{org}, 'DIGITALOCEAN-157-230-0-0',
		'the address keeps the raw WHOIS name');
	is($groups[0]{ips}[1]{org}, 'DIGITALOCEAN-157-230-0-0',
		'and so does the second address');
	is($groups[0]{total}, 6, 'both are counted');
};

subtest 'an address in two reports is counted once' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report(make_report(records => [ [ '91.198.174.20', 2, 'fail', 'fail' ] ]));
	$dmarc->parse_report(make_report(records => [ [ '91.198.174.20', 3, 'fail', 'fail' ] ]));

	my %map = ('91.198.174.20' => { 'org' => 'Example Hosting', 'abuse' => 'abuse@example.com' });
	my @groups = with_lookup(\%map, sub { $dmarc->abuse_groups() });

	is(scalar(@groups), 1, 'one group');
	is(scalar(@{ $groups[0]{ips} }), 1, 'one address, not two');
	is($groups[0]{ips}[0]{count}, 5, 'the counts are added');
	is($groups[0]{total}, 5, 'and so is the total');
};

subtest 'records with no contact are grouped together and marked empty' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report(make_report(records => [
		[ '203.0.113.8',  1, 'fail', 'fail' ],
		[ '203.0.113.9',  2, 'fail', 'fail' ],
	]));

	my %map = (
		'203.0.113.8' => { 'org' => 'Same Host', 'abuse' => '' },
		'203.0.113.9' => { 'org' => 'Same Host', 'abuse' => '' },
	);
	my @groups = with_lookup(\%map, sub { $dmarc->abuse_groups() });

	is(scalar(@groups), 1, 'one group with nothing to send to');
	is($groups[0]{contact}, '', 'the contact is empty');
	is(scalar(@{ $groups[0]{ips} }), 2, 'both addresses are listed');
	is($groups[0]{total}, 3, 'and both are counted');
};

subtest 'records with no contact are kept apart by owner' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report(make_report(records => [
		[ '203.0.113.8', 1, 'fail', 'fail' ],
		[ '203.0.113.9', 2, 'fail', 'fail' ],
	]));

	my %map = (
		'203.0.113.8' => { 'org' => 'One Host' },
		'203.0.113.9' => { 'org' => 'Another Host' },
	);
	my @groups = with_lookup(\%map, sub { $dmarc->abuse_groups() });

	is(scalar(@groups), 2, 'two owners with no contact are two groups, not one pile');
	is($groups[0]{org}, 'One Host', 'the first owner');
	is($groups[1]{org}, 'Another Host', 'the second owner');
};

subtest 'only forgeries are grouped' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report(make_report(records => [
		[ '67.205.23.146',  1, 'pass', 'pass' ],  # mine
		[ '34.201.186.177', 2, 'fail', 'fail' ],  # mine, failing
		[ '91.198.174.20',  3, 'pass', 'pass' ],  # unknown
		[ '64.227.112.18',  4, 'fail', 'fail' ],  # forgery
	]));

	my %map = map { $_ => { 'abuse' => "abuse\@$_.example" } } qw(67.205.23.146 34.201.186.177 91.198.174.20 64.227.112.18);
	my @groups = with_lookup(\%map, sub { $dmarc->abuse_groups() });

	is(scalar(@groups), 1, 'one group');
	is($groups[0]{contact}, 'abuse@64.227.112.18.example', 'the group is the forgery, not my own mail');
	is($groups[0]{total}, 4, 'with only the forged messages');
};

subtest 'the lookup is asked only about forging addresses' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report(make_report(records => [
		[ '67.205.23.146',  1, 'pass', 'pass' ],
		[ '34.201.186.177', 2, 'fail', 'fail' ],
		[ '91.198.174.20',  3, 'pass', 'pass' ],
		[ '64.227.112.18',  4, 'fail', 'fail' ],
	]));

	my @asked;
	my %map = ('64.227.112.18' => { 'abuse' => 'abuse@example.com' });
	with_lookup(\%map, sub {
		# A wrapper around the injected lookup, to see who it is asked about
		local *Email::Abuse::Investigator::DMARC::_lookup_contact = sub {
			my ($self, $ip) = @_;
			push @asked, $ip;
			return $map{$ip};
		};
		$dmarc->abuse_groups();
	});

	is_deeply(\@asked, [ '64.227.112.18' ], 'only the forging address was looked up');
};

subtest 'the default lookup copes with an address that has no reverse-DNS name' => sub {
	require Email::Abuse::Investigator::Whois;

	my $dmarc = new_reader();

	# The two network seams of the parent class are stubbed, so this test of
	# the default lookup makes no network call.
	local *Email::Abuse::Investigator::_reverse_dns = sub { return };
	local *Email::Abuse::Investigator::_whois_ip = sub {
		return { 'org' => 'DigitalOcean, LLC', 'abuse' => '', 'country' => 'US' };
	};

	my $found = $dmarc->_lookup_contact('192.0.2.10');

	is($found->{org}, 'DigitalOcean, LLC', 'the owner comes from WHOIS');
	is($found->{owner}, 'DigitalOcean', 'and the provider table names the owner');
	is($found->{abuse}, 'abuse@digitalocean.com',
		'with no rDNS name, the owner name finds the table, and the table gives the address');
	like($found->{form}, qr{digitalocean\.com/company/contact}, 'the form is carried through');
};

subtest 'the owner name finds the provider table' => sub {
	require Email::Abuse::Investigator::Whois;
	my $whois = Email::Abuse::Investigator::Whois->new();

	my $dmarc = new_reader();
	my $entry = $dmarc->_provider_from_org('DigitalOcean, LLC', $whois);

	ok($entry, 'a known owner is found');
	like($entry->{form}, qr/digitalocean\.com/, 'and its web form comes back');
	like($entry->{note}, qr/web form/, 'so does the reason to use it');

	my $network_name = $dmarc->_provider_from_org('DIGITALOCEAN-157-230-0-0', $whois);
	ok($network_name, 'a WHOIS network name finds the owner too');
	like($network_name->{form}, qr{digitalocean\.com}, 'and gives the web form');
	is($network_name->{name}, 'DigitalOcean', 'and the company name to show instead');

	is($dmarc->_provider_from_org('New Dream Network, LLC', $whois), undef,
		'an owner that is not in the table gives nothing');
	is($dmarc->_provider_from_org('', $whois), undef, 'an empty owner name gives nothing');
};

subtest 'an owner whose WHOIS name is a network name is still named by the table' => sub {
	require Email::Abuse::Investigator::Whois;
	my $whois = Email::Abuse::Investigator::Whois->new();

	# The two owners from the 12 December bandsman.co.uk report whose WHOIS
	# answer names the network, not the company.
	my %expected = (
		'124.243.185.192' => { 'org' => 'Huawei-Cloud-SG', 'abuse' => 'hwssecurity@huaweicloud.com', 'name' => 'Huawei Cloud' },
		'202.131.237.181' => { 'org' => 'MOBINET-MN',      'abuse' => 'abuse@mobinet.mn',          'name' => 'Mobinet' },
	);

	foreach my $ip (sort keys %expected) {
		my $want = $expected{$ip};
		my $dmarc = new_reader();

		# The two network seams are stubbed, so this makes no network call.
		local *Email::Abuse::Investigator::_reverse_dns = sub { return };
		local *Email::Abuse::Investigator::_whois_ip = sub {
			return { 'org' => $want->{'org'}, 'abuse' => $want->{'abuse'}, 'country' => '' };
		};

		my $found = $dmarc->_lookup_contact($ip);
		is($found->{org}, $want->{'org'}, "$ip keeps the raw WHOIS name");
		is($found->{owner}, $want->{'name'}, "$ip is named by the provider table");
		is($found->{abuse}, $want->{'abuse'}, "$ip reports to the address WHOIS gave");
	}

	# Huawei Cloud's reverse-DNS names find the same entry.
	my $huawei = $whois->provider_for_host('ecs-124-243-185-192.compute.hwclouds-dns.com');
	ok($huawei, 'a Huawei Cloud reverse-DNS name finds the table');
	is($huawei->{name}, 'Huawei Cloud', 'and gives the company name');

	is($whois->provider_for_host('mobinet.mn')->{name}, 'Mobinet', 'mobinet.mn names Mobinet');

	# A domain that is not in the table names nobody.
	my $dmarc = new_reader();
	is($dmarc->_provider_from_abuse('abuse@example.invalid', $whois), undef,
		'a domain that is not in the table gives nothing');
	is($dmarc->_provider_from_abuse('', $whois), undef, 'and an empty address gives nothing');
};

subtest 'a network name that ends in a region code finds the provider table' => sub {
	require Email::Abuse::Investigator::Whois;
	my $whois = Email::Abuse::Investigator::Whois->new();

	# DigitalOcean's APNIC network, as live WHOIS named it on 8 December 2026.
	my $dmarc = new_reader();
	my $entry = $dmarc->_provider_from_org('DIGITALOCEAN-AP', $whois);

	ok($entry, 'the APNIC network name finds the owner');
	is($entry->{name}, 'DigitalOcean', 'and gives the company name');
	like($entry->{form}, qr{digitalocean\.com/company/contact}, 'and the web form');
};

subtest 'an address at a registry is no contact' => sub {
	my $dmarc = new_reader();

	ok($dmarc->_is_referral('no-email@apnic.net'), 'APNIC placeholder address');
	ok($dmarc->_is_referral('search-apnic-not-arin@apnic.net'), 'APNIC search referral address');
	ok($dmarc->_is_referral('abuse@ripe.net'), 'RIPE referral address');
	ok($dmarc->_is_referral('no-email@example.net'), 'the placeholder name at any domain');
	ok(!$dmarc->_is_referral('abuse@digitalocean.com'), 'an owner address is not a referral');
	ok(!$dmarc->_is_referral('abuse@ripe.net.example.org'), 'a name that ends the same way is not one');
	ok(!$dmarc->_is_referral(''), 'and an empty address is not one');
};

subtest 'a DigitalOcean APNIC address goes to the form, not to APNIC' => sub {
	require Email::Abuse::Investigator::Whois;

	my $dmarc = new_reader();

	# A DIGITALOCEAN-AP answer: the network name, and APNIC's referral mailbox.
	local *Email::Abuse::Investigator::_reverse_dns = sub { return };
	local *Email::Abuse::Investigator::_whois_ip = sub {
		return { 'org' => 'DIGITALOCEAN-AP', 'abuse' => 'no-email@apnic.net', 'country' => 'SG' };
	};

	my $found = $dmarc->_lookup_contact('103.253.144.10');

	is($found->{org}, 'DIGITALOCEAN-AP', 'the raw WHOIS name is kept');
	is($found->{owner}, 'DigitalOcean', 'the provider table names the owner');
	is($found->{abuse}, 'abuse@digitalocean.com', 'the referral address is not the contact');
	like($found->{form}, qr{digitalocean\.com/company/contact}, 'and the web form comes back');
};

subtest 'network names that do not resemble the owner find their abuse desk' => sub {
	require Email::Abuse::Investigator::Whois;
	my $whois = Email::Abuse::Investigator::Whois->new();

	is($whois->provider_abuse_for_network('SD-VIN')->{email}, 'abuse@ovh.us',
		'SD-VIN is OVH US');
	is($whois->provider_abuse_for_network('CLOUDWEBMANAGE-EU-FR')->{email}, 'abuse@cloudwm.com',
		'CLOUDWEBMANAGE-EU-FR is Cloud Web Manage');
	is($whois->provider_abuse_for_network('not-a-network'), undef,
		'an unknown network name gives nothing');

	my %expected = (
		'113.30.191.115' => {
			'rdns' => '', 'org' => 'CLOUDWEBMANAGE-EU-FR', 'abuse' => 'no-email@apnic.net',
			'name' => 'Cloud Web Manage', 'contact' => 'abuse@cloudwm.com',
		},
		'144.202.73.92' => {
			'rdns' => '144.202.73.92.vultrusercontent.com', 'org' => 'NET-144-202-72-0-23', 'abuse' => '',
			'name' => 'Vultr', 'contact' => 'abuse@vultr.com',
		},
		'135.148.100.76' => {
			'rdns' => 'ns1008247.ip-135-148-100.us', 'org' => 'SD-VIN', 'abuse' => '',
			'name' => 'OVH US', 'contact' => 'abuse@ovh.us',
		},
	);

	foreach my $ip (sort keys %expected) {
		my $want = $expected{$ip};
		my $dmarc = new_reader();

		local *Email::Abuse::Investigator::_reverse_dns = sub { return $want->{'rdns'} };
		local *Email::Abuse::Investigator::_whois_ip = sub {
			return { 'org' => $want->{'org'}, 'abuse' => $want->{'abuse'}, 'country' => '' };
		};

		my $found = $dmarc->_lookup_contact($ip);
		is($found->{org}, $want->{'org'}, "$ip keeps the raw WHOIS name");
		is($found->{owner}, $want->{'name'}, "$ip is named by the provider table");
		is($found->{abuse}, $want->{'contact'}, "$ip reports to the right abuse desk");
	}
};

subtest 'a referral address leaves a group with no contact' => sub {
	my $dmarc = new_reader();
	$dmarc->parse_report(make_report(records => [ [ '203.0.113.8', 2, 'fail', 'fail' ] ]));

	# WHOIS gives the registry's own mailbox for an owner the table does not
	# know, so the group waits for a person.
	local *Email::Abuse::Investigator::_reverse_dns = sub { return };
	local *Email::Abuse::Investigator::_whois_ip = sub {
		return { 'org' => 'RIPE-NCC-END', 'abuse' => 'abuse@ripe.net', 'country' => 'NL' };
	};

	my @groups = $dmarc->abuse_groups();

	is(scalar(@groups), 1, 'one group');
	is($groups[0]{contact}, '', 'the registry mailbox is no contact');
	is($groups[0]{form_first}, 0, 'and no web form is known');
	is($groups[0]{total}, 2, 'the messages are still counted');
};

done_testing();
