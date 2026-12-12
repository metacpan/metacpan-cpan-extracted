use 5.014;
use warnings;

use Test::More;

use SimpleDNSPlus::Record;
use SimpleDNSPlus::ZoneFile;

# A warning from the code under test is a defect: it is kept and fails the last test.
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, $_[0] };

my $SOA = 'ns1.example.com. hostmaster.example.com. 2026010101 7200 900 1209600 3600';

sub zone_file {
  my (%arguments) = @_;
  return SimpleDNSPlus::ZoneFile->new(zone => 'example.com', %arguments);
}

# A zone file of example.com that already has its SOA record.
sub started {
  my (%arguments) = @_;
  my $zone_file = zone_file(%arguments);
  $zone_file->add_record(name => 'example.com', type => 'SOA', data => $SOA);
  return $zone_file;
}

# One record as a line of text: undef is shown as "-", and a record with no TTL of its own may
# be shown with the default TTL that reading a zone file gives it.
sub shown {
  my ($record, $default_ttl) = @_;
  return join q{ | }, map { $_ // q{-} } $record->name, $record->type, $record->ttl // $default_ttl,
    $record->data, $record->comment;
}

sub refused {
  my ($code, $argument, $like, $label) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', "$label: the error") or return;
  is($error->argument, $argument, "$label: the argument named");
  like($error->message, $like, "$label: the message");
  return;
}

subtest 'a new zone file' => sub {
  my $zone_file = zone_file();
  isa_ok($zone_file, 'SimpleDNSPlus::ZoneFile');
  is($zone_file->zone,        'example.com', 'zone');
  is($zone_file->default_ttl, undef,         'no default TTL');
  is($zone_file->soa,         undef,         'no SOA');
  is_deeply([$zone_file->records], [], 'no records');

  is(SimpleDNSPlus::ZoneFile->new(zone => 'example.com.')->zone, 'example.com', 'a dot is removed');
  is(SimpleDNSPlus::ZoneFile->new(zone => q{.})->zone, q{.}, 'but not the one of the root');
  is(zone_file(default_ttl => '0300')->default_ttl,    300,  'a default TTL');
  is(zone_file(default_ttl => 0)->default_ttl,         0,    'a default TTL of zero');
  is(zone_file(default_ttl => 2_147_483_647)->default_ttl, 2_147_483_647,
    'the largest default TTL');

  my @records =
    map { SimpleDNSPlus::Record->new(name => "$_.example.com", type => 'A', data => '192.0.2.1') }
    qw(a b);
  is_deeply([zone_file(records => \@records)->records], \@records, 'records to start with');
};

subtest 'arguments that are refused' => sub {
  refused(sub { SimpleDNSPlus::ZoneFile->new }, 'zone', qr/name of the zone is needed/, 'no zone');
  refused(
    sub { SimpleDNSPlus::ZoneFile->new(zone => q{}) },
    'zone',
    qr/name of the zone is needed/,
    'an empty zone'
  );
  refused(
    sub { SimpleDNSPlus::ZoneFile->new(zone => "a\n") },
    'zone', qr/spaces or line breaks/,
    'a line break'
  );
  refused(
    sub { zone_file(text => q{}) },
    'text',
    qr/Unknown argument 'text'/,
    'an argument of parse'
  );
  refused(sub { zone_file(default_ttl => '1h') },
    'default_ttl', qr/not '1h'/, 'a default TTL with a unit');
  refused(sub { zone_file(default_ttl => -1) },
    'default_ttl', qr/not '-1'/, 'a default TTL below zero');
  refused(
    sub { zone_file(default_ttl => 2_147_483_648) },
    'default_ttl',
    qr/not '2147483648'/,
    'a default TTL above the largest'
  );
  refused(
    sub { zone_file(records => {}) },
    'records',
    qr/reference to a list/,
    'records that are no list'
  );
  refused(
    sub { zone_file(records => ['www A 192.0.2.1']) },
    'record',
    qr/is a SimpleDNSPlus::Record/,
    'a record that is text'
  );
};

subtest 'adding records' => sub {
  my $zone_file = zone_file();
  my $first = $zone_file->add_record(name => 'www.example.com.', type => 'a', data => '192.0.2.10');
  isa_ok($first, 'SimpleDNSPlus::Record', 'what add_record returns');
  is(shown($first), 'www.example.com | A | - | 192.0.2.10 | -', 'made from the values given');

  my $made =
    SimpleDNSPlus::Record->new(name => 'EXAMPLE.com', type => 'SOA', data => $SOA, ttl => 60);
  my $added = $zone_file->add_record($made);
  is($added,          $made, 'a record object is added as it is');
  is($zone_file->soa, $made, 'and found as the SOA when it is one');

  $zone_file->add_record(name => 'Mail.Example.Com', type => 'MX', data => '10 mx.other.test.');
  is_deeply(
    [map { $_->name } $zone_file->records],
    ['www.example.com', 'EXAMPLE.com', 'Mail.Example.Com'],
    'records are kept in the order they were added'
  );
};

subtest 'records that are refused' => sub {
  my $zone_file = started();
  my $add       = sub {
    my @fields = @_;
    return sub { $zone_file->add_record(@fields) }
  };
  my %a = (type => 'A', data => '192.0.2.1');

  refused($add->('www A 192.0.2.1'), 'record', qr/is a SimpleDNSPlus::Record/, 'text');
  refused($add->({ name => 'www' }), 'record', qr/is a SimpleDNSPlus::Record/, 'a hash');
  refused($add->($zone_file),        'record', qr/is a SimpleDNSPlus::Record/, 'another object');
  refused($add->(undef),             'record', qr/is a SimpleDNSPlus::Record/, 'nothing');
  refused($add->(name => 'www.example.com', type => 'A'),
    'data', qr/needs data/, 'values a record refuses');
  refused(
    $add->(%a, name => 'www'),
    'name',
    qr/'www' is not a name of the zone example.com/,
    'a name without the zone'
  );
  refused(
    $add->(%a, name => 'www.other.test'),
    'name',
    qr/not a name of the zone/,
    'a name of another zone'
  );
  refused(
    $add->(%a, name => 'badexample.com'),
    'name',
    qr/not a name of the zone/,
    'a name that only ends like the zone'
  );
  refused(
    $add->(%a, name => '.example.com'),
    'name',
    qr/not a name of the zone/,
    'a name with no first label'
  );
  refused($add->(%a, name => 'com'), 'name', qr/not a name of the zone/, 'a name above the zone');
  refused(
    $add->(name => 'example.com', type => 'SOA', data => $SOA),
    'data', qr/only one SOA record/,
    'a second SOA'
  );
  is(scalar(() = $zone_file->records), 1, 'and none of them was added');

  my $empty   = zone_file();
  my $add_soa = sub {
    my ($name, $data) = @_;
    return sub { $empty->add_record(name => $name, type => 'SOA', data => $data) }
  };
  refused(
    $add_soa->('www.example.com', $SOA),
    'data',
    qr/SOA record is for 'www[.]example[.]com', not for the zone/,
    'an SOA for another name'
  );
  refused(
    $add_soa->('example.com', 'ns1.example.com. hostmaster.example.com. 1 2 3 4'),
    'data',
    qr/two names and five numbers/,
    'an SOA one field short'
  );
  refused(
    $add_soa->('example.com', "$SOA 1"),
    'data',
    qr/two names and five numbers/,
    'an SOA one field long'
  );
  refused(
    $add_soa->('example.com', 'ns1.example.com. hostmaster.example.com. 1 2h 3 4 5'),
    'data',
    qr/two names and five numbers/,
    'an SOA with a unit in a time'
  );
  refused(
    $add_soa->('example.com', 'ns1.example.com. hostmaster.example.com. x 2 3 4 5'),
    'data',
    qr/two names and five numbers/,
    'an SOA with a serial that is not a number'
  );
  is($empty->soa, undef, 'and none of them became the SOA');
};

subtest 'the text of a zone file' => sub {
  my $zone_file = zone_file(default_ttl => 3600);
  $zone_file->add_record(
    name => 'www.example.com',
    type => 'CNAME',
    data => 'example.com.',
    ttl  => 300
  );
  $zone_file->add_record(name => 'example.com', type => 'SOA', data => $SOA);
  $zone_file->add_record(
    name => 'example.com',
    type => 'NS',
    data => 'ns1.example.com.',
    ttl  => 3600
  );
  $zone_file->add_record(name => 'EXAMPLE.COM', type => 'TXT', data => '"v=spf1 mx -all"');
  $zone_file->add_record(
    name    => 'mail.example.com',
    type    => 'A',
    data    => '192.0.2.25',
    comment => 'mail server'
  );
  $zone_file->add_record(name => 'Ns1.Example.Com', type => 'A', data => '192.0.2.1', ttl => 0);
  $zone_file->add_record(name => '*.wild.example.com', type => 'A', data => '192.0.2.99');
  $zone_file->add_record(
    name => '_sip._tcp.example.com',
    type => 'SRV',
    data => '10 60 5060 sip.example.com.'
  );
  $zone_file->add_record(name => 'x.example.com', type => 'TYPE65534', data => '\\# 4 0A000001');
  $zone_file->add_record(name => 'a.b.example.com.example.com', type => 'A', data => '192.0.2.2');

  my $expected = join q{},
    map { "$_\r\n" } (
    '$TTL 3600',
    "\@\tIN\tSOA\tns1.example.com. hostmaster.example.com. ( 2026010101 7200 900 1209600 3600 )",
    "www\t300\tIN\tCNAME\texample.com.",
    "\@\tIN\tNS\tns1.example.com.",
    "\@\tIN\tTXT\t\"v=spf1 mx -all\"",
    "mail\tIN\tA\t192.0.2.25 ;mail server",
    "Ns1\t0\tIN\tA\t192.0.2.1",
    "*.wild\tIN\tA\t192.0.2.99",
    "_sip._tcp\tIN\tSRV\t10 60 5060 sip.example.com.",
    "x\tIN\tTYPE65534\t\\# 4 0A000001",
    "a.b.example.com\tIN\tA\t192.0.2.2",
    );
  is($zone_file->as_string, $expected,
    'the SOA first, relative names, and a TTL only where it differs');
  is($zone_file->as_string, $expected, 'and the same when asked again');
};

subtest 'the $TTL line' => sub {
  my $with_ttl = zone_file();
  $with_ttl->add_record(name => 'example.com',     type => 'SOA', data => $SOA,         ttl => 900);
  $with_ttl->add_record(name => 'www.example.com', type => 'A',   data => '192.0.2.10', ttl => 60);
  $with_ttl->add_record(name => 'ftp.example.com', type => 'A',   data => '192.0.2.11');
  is(
    $with_ttl->as_string,
    "\$TTL 900\r\n\@\tIN\tSOA\tns1.example.com. hostmaster.example.com. ( 2026010101 7200 900 1209600 3600 )\r\n"
      . "www\t60\tIN\tA\t192.0.2.10\r\nftp\tIN\tA\t192.0.2.11\r\n",
    'is the TTL of the SOA when no default was given'
  );
  like(started()->as_string, qr/\A\$TTL 3600\r\n\@\tIN\tSOA\t/, 'or the last number of the SOA');
  like(
    started(default_ttl => 0)->as_string,
    qr/\A\$TTL 0\r\n/,
    'and a default of zero is a default'
  );

  my $other = zone_file(default_ttl => 60);
  $other->add_record(name => 'example.com', type => 'SOA', data => $SOA, ttl => 900);
  like(
    $other->as_string,
    qr/\A\$TTL 60\r\n\@\t900\tIN\tSOA\t/,
    'the SOA shows its TTL when it is not the default'
  );
};

subtest 'a zone file that cannot be written' => sub {
  refused(sub { zone_file()->as_string }, 'records', qr/needs an SOA record/, 'no records');

  my $no_soa = zone_file(default_ttl => 60);
  $no_soa->add_record(name => 'www.example.com', type => 'A', data => '192.0.2.10');
  refused(sub { $no_soa->as_string }, 'records', qr/needs an SOA record/, 'no SOA');

  my $parsed = SimpleDNSPlus::ZoneFile->parse(zone => 'example.com', text => q{});
  refused(
    sub { $parsed->as_string },
    'records',
    qr/needs an SOA record/,
    'an empty text that was read'
  );
};

subtest 'data that would not read back' => sub {
  my %cases = (
    '192.0.2.1 ; not a comment' => 'a ";" outside quotes',
    '192.0.2.1;x'               => 'a ";" with no space before it',
    '"never closed'             => 'a quote that is not closed',
    '"closed" "open'            => 'a second quote that is not closed',
    'one ( two'                 => 'a "(" that is not closed',
    'one ) two'                 => 'a ")" alone',
    '( )'                       => 'only parentheses',
    'back\\'                    => 'a backslash at the end',
    'x\\999'                    => 'an escape above 255',
  );
  for my $data (sort keys %cases) {
    my $zone_file = started();
    $zone_file->add_record(name => 'bad.example.com', type => 'TXT', data => $data);
    refused(
      sub { $zone_file->as_string },
      'data', qr/TXT record 'bad[.]example[.]com' cannot be written/,
      $cases{$data}
    );
  }

  my $zone_file = started();
  $zone_file->add_record(
    name => 'example.com',
    type => 'TXT',
    data => qq{"one  two"\t ( "three;" )  \\;}
  );
  like(
    $zone_file->as_string,
    qr/\@\tIN\tTXT\t"one  two" "three;" \\;\r\n\z/,
    'data that reads back is written with single spaces and without parentheses'
  );
};

subtest 'names that would not read back' => sub {
  my @names = (
    'a;b.example.com',  'a(b.example.com',  'a)b.example.com', 'a"b".example.com',
    '"a".example.com',  '$TTL.example.com', '@.example.com',   'a\\.example.com',
    'a\\9.example.com', '().example.com',
  );
  for my $name (@names) {
    my $zone_file = started();
    $zone_file->add_record(name => $name, type => 'A', data => '192.0.2.1');
    refused(sub { $zone_file->as_string },
      'name', qr/name '\Q$name\E' cannot be written in a zone file/, $name);
  }

  my $escaped = started();
  $escaped->add_record(name => 'a\\;b\\(c\\).example.com', type => 'A', data => '192.0.2.1');
  like(
    $escaped->as_string,
    qr/\r\na\\;b\\\(c\\\)\tIN\tA\t192[.]0[.]2[.]1\r\n\z/,
    'a name with its special characters escaped is written'
  );
};

subtest 'records outside the zone' => sub {
  my $text =
    "\$TTL 60\n\@ SOA $SOA\nns.other.test. A 192.0.2.1\n. TXT \"root\"\na\\.b.other.test. A 192.0.2.2\n";
  my $zone_file = SimpleDNSPlus::ZoneFile->parse(zone => 'example.com', text => $text);
  is(
    $zone_file->as_string,
    "\$TTL 60\r\n\@\tIN\tSOA\tns1.example.com. hostmaster.example.com. ( 2026010101 7200 900 1209600 3600 )\r\n"
      . "ns.other.test.\tIN\tA\t192.0.2.1\r\n.\tIN\tTXT\t\"root\"\r\na\\.b.other.test.\tIN\tA\t192.0.2.2\r\n",
    'are written with their complete name and a dot'
  );
};

subtest 'the root zone' => sub {
  my $root = SimpleDNSPlus::ZoneFile->new(zone => q{.}, default_ttl => 60);
  $root->add_record(
    name => q{.},
    type => 'SOA',
    data => 'a.root-servers.net. nstld.verisign-grs.com. 1 2 3 4 5'
  );
  $root->add_record(name => q{.},                 type => 'NS', data => 'a.root-servers.net.');
  $root->add_record(name => 'com',                type => 'NS', data => 'a.gtld-servers.net.');
  $root->add_record(name => 'a.root-servers.net', type => 'A',  data => '198.51.100.4');
  my $text = $root->as_string;
  is(
    $text,
    "\$TTL 60\r\n\@\tIN\tSOA\ta.root-servers.net. nstld.verisign-grs.com. ( 1 2 3 4 5 )\r\n"
      . "\@\tIN\tNS\ta.root-servers.net.\r\ncom\tIN\tNS\ta.gtld-servers.net.\r\n"
      . "a.root-servers.net\tIN\tA\t198.51.100.4\r\n",
    'is written with every name relative to it'
  );
  is_deeply(
    [map { shown($_) } SimpleDNSPlus::ZoneFile->parse(zone => q{.}, text => $text)->records],
    [map { shown($_, 60) } $root->records],
    'and reads back'
  );
};

# One record of every type the old parser of 2015 knew, and of the types the servers were
# tried with, as the data a zone file has for them.
my @samples = (
  [A      => '192.0.2.70'],
  [A6     => '64 ::1234:5678:9abc:def0 subnet.example.com.'],
  [AAAA   => '2001:db8::70'],
  [AFSDB  => '1 afs.example.net.'],
  [ALIAS  => 'target.example.net.'],
  [ATMA   => '+358.400.1234567'],
  [CAA    => '0 issue "ca.example.net"'],
  [CNAME  => 'target.example.net.'],
  [DNAME  => 'target.example.net.'],
  [DNSKEY => '256 3 8 AwEAAbSe6uNPx4LPwtWSz1L2BP+qdkSs0KXLs6lJZE+FlhjqfAokwmzb'],
  [DS     => '12345 8 2 0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF'],
  [HINFO  => '"PC" "Windows"'],
  [HTTPS  => '1 . alpn="h2"'],
  [ISDN   => '"150862028003217" "004"'],
  [LOC    => '51 30 12.748 N 0 07 39.611 W 0.00m'],
  [MB     => 'mailhost.example.com.'],
  [MG     => 'member.example.com.'],
  [MINFO  => 'owner.example.com. errors.example.com.'],
  [MR     => 'newbox.example.com.'],
  [MX     => '20 mx.example.net.'],
  [NAPTR  => '100 10 "u" "E2U+sip" "!^.*$!sip:info@example.net!" .'],
  [NS     => 'ns.example.net.'],
  [NSAP   => '0x47.0005.80.005a00.0000.0001.e133.ffffff000161.00'],
  [NSEC   => 'next.example.com. A RRSIG NSEC'],
  [PTR    => 'host.example.net.'],
  [RP     => 'admin.example.net. info.example.net.'],
  [RRSIG  => 'A 8 3 3600 20270109033322 20261210023322 49143 example.com. rPogk8gPw3SVLSvFRn0e=='],
  [RT     => '10 relay.example.com.'],
  [SPF    => '"v=spf1 -all"'],
  [SRV    => '0 5 443 server.example.net.'],
  [SSHFP  => '1 1 123456789abcdef67890123456789abcdef67890'],
  [SVCB   => '1 svc.example.net.'],
  [TLSA   => '3 1 1 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'],
  [TXT    => '"text with ; semicolon" "and \\"escaped\\" quotes" "(parentheses)" plain\\;word'],
  [TYPE65534 => '\\# 4 0A000001'],
  [URI       => '10 1 "https://example.net/"'],
  [WKS       => '192.0.2.1 TCP smtp telnet ftp'],
  [X25       => '"311061700956"'],
  [BOGUS     => 'data'],
);

subtest 'every record type reads back as it was written' => sub {
  my $zone_file = started(default_ttl => 3600);
  for my $sample (@samples) {
    my ($type, $data) = @{$sample};
    $zone_file->add_record(
      name => 'probe-' . lc($type) . '.example.com',
      type => $type,
      data => $data
    );
    $zone_file->add_record(
      name    => 'example.com',
      type    => $type,
      data    => $data,
      ttl     => 120,
      comment => "a $type"
    );
  }
  my $read = SimpleDNSPlus::ZoneFile->parse(zone => 'example.com', text => $zone_file->as_string);
  is(scalar(() = $read->records), 1 + 2 * @samples, 'no record is lost');
  is_deeply(
    [map { shown($_) } $read->records],
    [map { shown($_, 3600) } $zone_file->records],
    'and each is as it was, with the default TTL where it had none'
  );
  is($read->as_string, $zone_file->as_string, 'and writing what was read gives the same text');
};

subtest 'a zone file as text' => sub {
  my $given = "; kept as it is\n\$TTL 1h\n\@ IN SOA $SOA\nwww IN A 192.0.2.1\n";
  my $read  = SimpleDNSPlus::ZoneFile->parse(zone => 'example.com', text => $given);
  is($read->text, $given, 'one that was read is the text it was read from');
  is("$read",     $given, 'and that is what it is where a text is wanted');
  ok($read eq $given, 'so it compares as that text does');
  isnt($read->as_string, $given, 'which is not the text this module writes');

  $read->add_record(name => 'ftp.example.com', type => 'A', data => '192.0.2.2');
  is($read->text, $read->as_string, 'with a record added, it is the text that is written');
  like("$read", qr/^ftp\tIN\tA\t192[.]0[.]2[.]2\r\n\z/m, 'with that record in it');

  my $built = started();
  is("$built", $built->as_string, 'one that was built is the text that is written');

  my $new = zone_file();
  is("$new", q{}, 'one with no records is the empty text');
  ok($new, 'and is true all the same');
  my $empty = SimpleDNSPlus::ZoneFile->parse(zone => 'example.com', text => q{});
  is("$empty", q{}, 'so is one read from the empty text');
  ok($empty, 'which is true as well');

  $new->add_record(name => 'www.example.com', type => 'A', data => '192.0.2.1');
  my $error = eval { my $text = "$new"; 1 } ? undef : $@;
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'one with records and no SOA, as text');
};

is_deeply(\@warnings, [], 'nothing warned');

done_testing;
