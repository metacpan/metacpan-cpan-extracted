use 5.014;
use warnings;

use Test::More;

use SimpleDNSPlus::ZoneFile;

# A warning from the code under test is a defect: it is kept and fails the last test.
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, $_[0] };

sub parsed {
  my ($text, $zone) = @_;
  return SimpleDNSPlus::ZoneFile->parse(zone => $zone // 'example.com', text => $text);
}

# One record as a line of text, to compare many at once: undef is shown as "-".
sub shown {
  my ($record) = @_;
  return join q{ | }, map { $_ // q{-} } $record->name, $record->type, $record->ttl, $record->data,
    $record->comment;
}

sub records_of {
  return [map { shown($_) } parsed(@_)->records];
}

# The data the parser gives for one record line of the zone example.com.
sub data_of {
  my ($line) = @_;
  return (parsed("\$TTL 60\n$line\n")->records)[0]->data;
}

sub fails {
  my ($text, $line, $like, $label) = @_;
  my $error = eval { parsed($text); 1 } ? undef : $@;
  isa_ok($error, 'SimpleDNSPlus::Error::Parse', "$label: the error") or return;
  is($error->line_number, $line, "$label: the line");
  like($error->message, $like,                        "$label: the message");
  like($error->message, qr/\AZone file line $line: /, "$label: the message names the line");
  return;
}

my $SOA = 'ns1.example.com. hostmaster.example.com. 2026010101 7200 900 1209600 3600';

# The same zone the way Simple DNS Plus 5.x writes it, the way 6.0 and later write it, and
# the way a person may write it for BIND.
my $old_layout = join q{},
  map { "$_\r\n" } (
  '$TTL 3600',
  "\@\tIN\tSOA\tns1.example.com. hostmaster.example.com. ( 2026010101 7200 900 1209600 3600 )",
  "\@\tIN\tNS\tns1.example.com.",
  "\@\tIN\tMX\t10 mail.example.com.",
  "\@\tIN\tTXT\t\"v=spf1 mx -all\"",
  "mail\tIN\tA\t192.0.2.25 ; mail server",
  "ns1\tIN\tA\t192.0.2.1",
  "www\t300\tIN\tCNAME\texample.com.",
  "*.wild\tIN\tA\t192.0.2.99",
  "_sip._tcp\tIN\tSRV\t10 60 5060 sip.example.com.",
  );
my $new_layout = join q{},
  map { "$_\r\n" } (
  '$TTL 3600',
  "\@\t\tIN SOA\t( ns1.example.com. ; Primary DNS server",
  "\t\t\t  hostmaster.example.com. ; Responsible person",
  "\t\t\t  2026010101   ; Serial number",
  "\t\t\t  7200         ; Refresh",
  "\t\t\t  900          ; Retry",
  "\t\t\t  1209600      ; Expire",
  "\t\t\t  3600       ) ; Minimum TTL",
  "\t\tNS\tns1.example.com.",
  "\t\tMX\t10 mail.example.com.",
  "\t\tTXT\t\"v=spf1 mx -all\"",
  "mail\t\tA\t192.0.2.25 ;mail server",
  "ns1\t\tA\t192.0.2.1",
  "www\t300\tCNAME\t@",
  "*.wild\t\tA\t192.0.2.99",
  "_sip._tcp\t\tSRV\t10 60 5060 sip.example.com.",
  );
my $by_hand = <<'ZONE';
; example.com, kept by hand
$ORIGIN example.com.
$TTL 1h

@   IN  SOA ns1 hostmaster (
            2026010101  ; serial
            2h          ; refresh
            15m         ; retry
            2w          ; expire
            1H )        ; minimum

    in  ns  ns1
        mx  10 mail
        txt "v=spf1 mx -all"

mail            a       192.0.2.25  ; mail server
ns1             A       192.0.2.1
www     5m  IN  CNAME   @
*.wild          A       192.0.2.99
_sip._tcp       SRV     10 60 5060 sip
ZONE

my $expected = [
  "example.com | SOA | 3600 | $SOA | -",
  'example.com | NS | 3600 | ns1.example.com. | -',
  'example.com | MX | 3600 | 10 mail.example.com. | -',
  'example.com | TXT | 3600 | "v=spf1 mx -all" | -',
  'mail.example.com | A | 3600 | 192.0.2.25 | mail server',
  'ns1.example.com | A | 3600 | 192.0.2.1 | -',
  'www.example.com | CNAME | 300 | example.com. | -',
  '*.wild.example.com | A | 3600 | 192.0.2.99 | -',
  '_sip._tcp.example.com | SRV | 3600 | 10 60 5060 sip.example.com. | -',
];

subtest 'the three layouts' => sub {
  is_deeply(records_of($old_layout), $expected, 'the layout of Simple DNS Plus 5.x');
  is_deeply(records_of($new_layout), $expected, 'the layout of Simple DNS Plus 6.0 and later');
  is_deeply(records_of($by_hand),    $expected, 'a file written by hand');
  is_deeply(records_of($by_hand =~ s/\n/\r/gr), $expected, 'the same with other line breaks');
};

subtest 'what the zone file object holds' => sub {
  my $zone_file = parsed($new_layout, 'Example.COM.');
  isa_ok($zone_file, 'SimpleDNSPlus::ZoneFile');
  is($zone_file->zone,        'Example.COM', 'the zone as it was given, without the dot');
  is($zone_file->default_ttl, 3600,          'the default TTL');
  isa_ok($zone_file->soa, 'SimpleDNSPlus::Record', 'the SOA');
  is($zone_file->soa->data,            $SOA,            'the data of the SOA');
  is(($zone_file->records)[0],         $zone_file->soa, 'which is also the first of the records');
  is(scalar(() = $zone_file->records), 9,               'the records');
  is(($zone_file->records)[1]->name,   'Example.COM', 'names are completed with the zone as given');
};

subtest 'a text with no records' => sub {
  for my $text (q{}, "\r\n", "; nothing here\n\n", "\$TTL 300\n") {
    my $zone_file = parsed($text);
    is_deeply([$zone_file->records], [], 'no records');
    is($zone_file->soa, undef, 'no SOA');
  }
  is(parsed(q{})->default_ttl,           undef, 'no default TTL');
  is(parsed("\$TTL 300\n")->default_ttl, 300,   'unless the text has one');
};

subtest 'names' => sub {
  my $text = join "\n", '$TTL 60',
    '@ A 192.0.2.1',
    'www A 192.0.2.2',
    'www.example.com. A 192.0.2.3',
    'nodot.example.com A 192.0.2.4',
    'WWW.Example.COM. A 192.0.2.5',
    'other.test. A 192.0.2.6',
    '. A 192.0.2.7',
    'a\\.b A 192.0.2.8',
    'end\\. A 192.0.2.9',
    'end\\\\. A 192.0.2.10',
    '* A 192.0.2.11',
    '300 A 192.0.2.12',
    'IN A 192.0.2.13',
    'a.b.c A 192.0.2.14',
    q{};
  is_deeply(
    [map { $_->name } parsed($text)->records],
    [
      'example.com',        'www.example.com',
      'www.example.com',    'nodot.example.com.example.com',
      'WWW.Example.COM',    'other.test',
      q{.},                 'a\\.b.example.com',
      'end\\..example.com', 'end\\\\',
      '*.example.com',      '300.example.com',
      'IN.example.com',     'a.b.c.example.com',
    ],
    'the zone itself, relative names, complete names, and names that only look like one'
  );
};

subtest 'a line that starts with a space takes the name before it' => sub {
  my $text =
      "\$TTL 60\nwww A 192.0.2.1\n  A 192.0.2.2\n\tAAAA 2001:db8::1\n\n ; note\n\tTXT \"x\"\n"
    . "ftp A 192.0.2.3\n\t300 A 192.0.2.4\n";
  is_deeply(
    records_of($text),
    [
      'www.example.com | A | 60 | 192.0.2.1 | -',
      'www.example.com | A | 60 | 192.0.2.2 | -',
      'www.example.com | AAAA | 60 | 2001:db8::1 | -',
      'www.example.com | TXT | 60 | "x" | -',
      'ftp.example.com | A | 60 | 192.0.2.3 | -',
      'ftp.example.com | A | 300 | 192.0.2.4 | -',
    ],
    'until the next line with a name'
  );
};

subtest 'the TTL, the class and the type' => sub {
  my $text = join "\n", '$TTL 1000',
    'a A 192.0.2.1',
    'b 300 A 192.0.2.2',
    'c IN A 192.0.2.3',
    'd 300 IN A 192.0.2.4',
    'e IN 300 A 192.0.2.5',
    'f in a 192.0.2.6',
    'g 0 A 192.0.2.7',
    'h 1h30m A 192.0.2.8',
    'i 1W IN A 192.0.2.9',
    'j IN 2d A 192.0.2.10',
    'k 1h30 A 192.0.2.11',
    'l 45s A 192.0.2.12',
    'm 2147483647 A 192.0.2.13',
    'n 1w2d3h4m5s A 192.0.2.14',
    q{};
  is_deeply(
    [map { join q{ }, $_->name =~ s/[.].*//r, $_->ttl, $_->type } parsed($text)->records],
    [
      'a 1000 A',
      'b 300 A',
      'c 1000 A',
      'd 300 A',
      'e 300 A',
      'f 1000 A',
      'g 0 A',
      'h 5400 A',
      'i 604800 A',
      'j 172800 A',
      'k 3630 A',
      'l 45 A',
      'm 2147483647 A',
      'n 788645 A',
    ],
    'both may be missing, come in either order, and the TTL may have units'
  );
};

subtest 'the $TTL line' => sub {
  my $text =
      "\$TTL 100\na A 192.0.2.1\n\$ttl 2h ; longer from here\nb A 192.0.2.2\nc 5 A 192.0.2.3\n"
    . "\$TTL 0\nd A 192.0.2.4\n";
  my $zone_file = parsed($text);
  is_deeply([map { $_->ttl } $zone_file->records], [100, 7200, 5, 0],
    'covers the records after it');
  is($zone_file->default_ttl, 100, 'and the first one is the default of the zone file');
};

subtest 'a file with no $TTL line' => sub {
  my $text =
    "\@ SOA ns1 hostmaster 1 2h 3m 4w 5m\n\@ NS ns1\nwww 60 A 192.0.2.1\nftp A 192.0.2.2\n";
  my $zone_file = parsed($text);
  is_deeply(
    [map { $_->ttl } $zone_file->records],
    [300, 300, 60, 60],
    'the SOA takes its last number, and the others the TTL before them'
  );
  is($zone_file->default_ttl, undef, 'and the zone file has no default');

  is_deeply(
    [map { $_->ttl } parsed("\@ 900 SOA ns1 hostmaster 1 2 3 4 5\n\@ NS ns1\n")->records],
    [900, 900],
    'the TTL of the SOA is used when it has one'
  );
  is_deeply(
    [map { $_->ttl } parsed("www A 192.0.2.1\nftp 60 A 192.0.2.2\n")->records],
    [undef, 60],
    'a record with nothing to take a TTL from has none'
  );
};

subtest 'the $ORIGIN line' => sub {
  my $text = join "\n", '$TTL 60',
    'a A 192.0.2.1',
    'a NS ns',
    '$ORIGIN sub',
    'b A 192.0.2.2',
    '@ NS ns',
    '$origin other.test. ; another zone altogether',
    'c MX 10 mail',
    '$ORIGIN deep.example.com.',
    'd CNAME @',
    '$ORIGIN .',
    'e CNAME f',
    '@ NS g',
    '$ORIGIN example.com.',
    '$ORIGIN @',
    'h CNAME @',
    q{};
  is_deeply(
    [map { join q{ }, $_->name, $_->data } parsed($text)->records],
    [
      'a.example.com 192.0.2.1',
      'a.example.com ns.example.com.',
      'b.sub.example.com 192.0.2.2',
      'sub.example.com ns.sub.example.com.',
      'c.other.test 10 mail.other.test.',
      'd.deep.example.com deep.example.com.',
      'e f.',
      '. g.',
      'h.example.com example.com.',
    ],
    'changes what names are completed with, in the name and in the data'
  );
};

subtest 'names in the data' => sub {
  my %cases = (
    'x NS ns'                  => 'ns.example.com.',
    'x NS ns.other.test.'      => 'ns.other.test.',
    'x NS @'                   => 'example.com.',
    'x NS .'                   => q{.},
    'x CNAME www'              => 'www.example.com.',
    'x DNAME to'               => 'to.example.com.',
    'x PTR host'               => 'host.example.com.',
    'x MB box'                 => 'box.example.com.',
    'x MD box'                 => 'box.example.com.',
    'x MF box'                 => 'box.example.com.',
    'x MG box'                 => 'box.example.com.',
    'x MR box'                 => 'box.example.com.',
    'x NSAP-PTR host'          => 'host.example.com.',
    'x NSEC next A RRSIG NSEC' => 'next.example.com. A RRSIG NSEC',
    'x NXT next A NXT'         => 'next.example.com. A NXT',
    'x MX 10 mail'             => '10 mail.example.com.',
    'x AFSDB 1 afs'            => '1 afs.example.com.',
    'x RT 10 relay'            => '10 relay.example.com.',
    'x KX 10 kx'               => '10 kx.example.com.',
    'x LP 10 l64'              => '10 l64.example.com.',
    'x HTTPS 1 svc alpn="h2"'  => '1 svc.example.com. alpn="h2"',
    'x HTTPS 1 . alpn="h2"'    => '1 . alpn="h2"',
    'x SVCB 0 @'               => '0 example.com.',
    'x RP admin info'          => 'admin.example.com. info.example.com.',
    'x MINFO owner errors'     => 'owner.example.com. errors.example.com.',
    'x TALINK before after'    => 'before.example.com. after.example.com.',
    'x PX 10 map822 mapx400'   => '10 map822.example.com. mapx400.example.com.',
    'x SRV 0 5 443 server'     => '0 5 443 server.example.com.',
    'x NAPTR 100 10 "u" "E2U+sip" "!^.*$!sip:info@example.net!" .' =>
      '100 10 "u" "E2U+sip" "!^.*$!sip:info@example.net!" .',
    'x NAPTR 100 10 "s" "SIP+D2U" "" _sip._udp' => '100 10 "s" "SIP+D2U" "" _sip._udp.example.com.',
    'x RRSIG A 8 3 3600 20270109033322 20261210023322 49143 @ AbCd==' =>
      'A 8 3 3600 20270109033322 20261210023322 49143 example.com. AbCd==',
    'x SIG A 8 3 3600 20270109033322 20261210023322 49143 signer AbCd==' =>
      'A 8 3 3600 20270109033322 20261210023322 49143 signer.example.com. AbCd==',
    'x A6 64 ::1 prefix' => '64 ::1 prefix.example.com.',
    'x A6 0 2001:db8::1' => '0 2001:db8::1',
  );
  for my $line (sort keys %cases) {
    is(data_of($line), $cases{$line}, $line =~ s/\Ax //r);
  }
  is(
    data_of('@ SOA ns1 hostmaster 1 2 3 4 5'),
    'ns1.example.com. hostmaster.example.com. 1 2 3 4 5',
    'SOA ns1 hostmaster 1 2 3 4 5'
  );
};

subtest 'data that is left as written' => sub {
  my %cases = (
    'x A 192.0.2.1'                            => '192.0.2.1',
    'x TXT "one  two"   "three"'               => '"one  two" "three"',
    'x TXT word'                               => 'word',
    'x TXT @'                                  => q{@},
    'x BOGUS data @ here'                      => 'data @ here',
    'x TYPE65534 \\# 4 0A000001'               => '\\# 4 0A000001',
    'x NS \\# 5 026E7300'                      => '\\# 5 026E7300',
    'x MX 10 "mail"'                           => '10 "mail"',
    'x CNAME "quoted.name"'                    => '"quoted.name"',
    'x LOC 51 30 12.748 N 0 07 39.611 W 0.00m' => '51 30 12.748 N 0 07 39.611 W 0.00m',
    'x DS 12345 8 2 0123ABCDEF ( 4567 )'       => '12345 8 2 0123ABCDEF 4567',
    'x CAA 0 issue "ca.example.net"'           => '0 issue "ca.example.net"',
    'x HINFO "PC" "Windows"'                   => '"PC" "Windows"',
    'x TXT a\\;b "c;d" e\\ f'                  => 'a\\;b "c;d" e\\ f',
    'x MX 10'                                  => '10',
  );
  for my $line (sort keys %cases) {
    is(data_of($line), $cases{$line}, $line =~ s/\Ax //r);
  }
};

subtest 'the SOA record' => sub {
  my $expected_soa = "example.com | SOA | 86400 | $SOA | -";
  is(records_of("\$TTL 1d\n\@ IN SOA ns1 hostmaster 2026010101 2h 15m 2w 1h\n")->[0],
    $expected_soa, 'units in its times become seconds');
  is(
    records_of("\$TTL 1d\nexample.com. SOA ns1 hostmaster 2026010101 7200 900 1209600 3600\n")->[0],
    $expected_soa, 'the zone name written out'
  );
  is(
    records_of("\$TTL 1d\nEXAMPLE.com. SOA ns1 hostmaster 2026010101 7200 900 1209600 3600\n")->[0],
    $expected_soa =~ s/\Aexample/EXAMPLE/r,
    'the zone name in another case'
  );
  is(
    records_of("\$TTL 1d\n\@ SOA ns1 hostmaster ( 2026010101 7200 900 1209600 3600 ) ; main\n")
      ->[0],
    $expected_soa =~ s/-\z/main/r,
    'a comment on its only line is its comment'
  );
  is(
    records_of("\@ 600 IN SOA ns1 hostmaster 1 2 3 4 5\n")->[0],
    'example.com | SOA | 600 | ns1.example.com. hostmaster.example.com. 1 2 3 4 5 | -',
    'its own TTL'
  );

  my $late = parsed("\$TTL 60\nwww A 192.0.2.1\n\@ SOA ns1 hostmaster 1 2 3 4 5\n");
  is($late->soa, ($late->records)[1],              'an SOA that is not the first record is found');
  is(($late->records)[0]->name, 'www.example.com', 'and the order of the file is kept');
};

subtest 'comments' => sub {
  my $text = "\$TTL 60 ; default\n; a line of its own\na A 192.0.2.1;one\nb A 192.0.2.2 ;  two  \n"
    . "c A 192.0.2.3 ;\nd TXT \"x ; y\" ; three ; four\ne TXT (\n  \"x\" ; inside\n  ) ; after\n";
  is_deeply(
    [map { $_->comment } parsed($text)->records],
    ['one', 'two', undef, 'three ; four', undef],
    'the comment on the line of a record is kept, and no other'
  );
};

subtest 'types the server may not have' => sub {
  my $text = "\$TTL 60\na BOGUS data\nb TYPE65534 \\# 4 0A000001\nc type1 \\# 4 C0000201\n"
    . "d URI 10 1 \"https://example.net/\"\ne NSAP-PTR host\n";
  is_deeply(
    records_of($text),
    [
      'a.example.com | BOGUS | 60 | data | -',
      'b.example.com | TYPE65534 | 60 | \\# 4 0A000001 | -',
      'c.example.com | TYPE1 | 60 | \\# 4 C0000201 | -',
      'd.example.com | URI | 60 | 10 1 "https://example.net/" | -',
      'e.example.com | NSAP-PTR | 60 | host.example.com. | -',
    ],
    'are records like any other'
  );
};

subtest 'records outside the zone' => sub {
  is_deeply(
    records_of("\$TTL 60\nns.other.test. A 192.0.2.1\n\$ORIGIN other.test.\nwww A 192.0.2.2\n"),
    ['ns.other.test | A | 60 | 192.0.2.1 | -', 'www.other.test | A | 60 | 192.0.2.2 | -'],
    'are kept'
  );
};

subtest 'the root zone' => sub {
  my $zone_file = parsed(
    "\$TTL 60\n\@ SOA a.root-servers.net. nstld 1 2 3 4 5\n\@ NS a.root-servers.net.\n"
      . "com NS a.gtld-servers.net.\n. TXT \"x\"\n",
    q{.}
  );
  is($zone_file->zone, q{.}, 'is named with a dot');
  is_deeply(
    [map { join q{ }, $_->name, $_->type, $_->data } $zone_file->records],
    [
      '. SOA a.root-servers.net. nstld. 1 2 3 4 5',
      '. NS a.root-servers.net.',
      'com NS a.gtld-servers.net.',
      '. TXT "x"',
    ],
    'and its names are not given a dot at the end'
  );
};

subtest 'a byte order mark' => sub {
  my $text = "\$TTL 60\nwww A 192.0.2.1\n";
  is_deeply(records_of("\x{FEFF}$text"),     records_of($text), 'as a character');
  is_deeply(records_of("\xEF\xBB\xBF$text"), records_of($text), 'as bytes');
  fails("www A 1\n\x{FEFF}\$TTL 60\n", 2, qr/the record has no type/, 'only at the start');
};

subtest 'arguments' => sub {
  my @cases = (
    ['zone', qr/name of the zone is needed/, 'no zone',             text => q{}],
    ['zone', qr/name of the zone is needed/, 'an empty zone',       text => q{}, zone => q{}],
    ['zone', qr/cannot have spaces/,         'a zone with a space', text => q{}, zone => 'a b'],
    ['text', qr/text of the zone file is needed/, 'no text',        zone => 'example.com'],
    [
      'origin', qr/Unknown argument 'origin'/, 'an unknown argument',
      zone   => 'x',
      text   => q{},
      origin => 'x'
    ],
    [
      'records', qr/Unknown argument 'records'/, 'an argument of new',
      zone    => 'x',
      text    => q{},
      records => []
    ],
  );
  for my $case (@cases) {
    my ($argument, $like, $label, @arguments) = @{$case};
    my $error = eval { SimpleDNSPlus::ZoneFile->parse(@arguments); 1 } ? undef : $@;
    isa_ok($error, 'SimpleDNSPlus::Error::Invalid', "$label: the error") or next;
    is($error->argument, $argument, "$label: the argument named");
    like($error->message, $like, "$label: the message");
  }
};

subtest 'directives that are refused' => sub {
  fails("\$TTL 60\n\$INCLUDE other.zone\n", 2, qr/directive \$INCLUDE is not supported/,
    '$INCLUDE');
  fails(
    "\$GENERATE 1-9 host\$ A 192.0.2.\$\n",    1,
    qr/directive \$GENERATE is not supported/, '$GENERATE'
  );
  fails("\n\n\$FOO bar\n",    3, qr/directive \$FOO is not supported/, 'an unknown one');
  fails("\$TTL\n",            1, qr/\$TTL takes one value/,            '$TTL with no value');
  fails("\$TTL 60 70\n",      1, qr/\$TTL takes one value/,            '$TTL with two values');
  fails("\$TTL soon\n",       1, qr/'soon' is not a TTL/,              '$TTL with a word');
  fails("\$TTL 1x\n",         1, qr/'1x' is not a TTL/,                '$TTL with a wrong unit');
  fails("\$TTL -1\n",         1, qr/'-1' is not a TTL/,                '$TTL below zero');
  fails("\$TTL 2147483648\n", 1, qr/'2147483648' is not a TTL/,        '$TTL above the largest');
  fails("\$TTL 4000w\n",      1, qr/'4000w' is not a TTL/,     '$TTL above the largest, in weeks');
  fails("\$ORIGIN\n",         1, qr/\$ORIGIN takes one value/, '$ORIGIN with no value');
  fails("\$ORIGIN a. b.\n",   1, qr/\$ORIGIN takes one value/, '$ORIGIN with two values');
  fails(
    "\$ORIGIN \"example.com.\"\n",
    1,
    qr/"example.com." cannot be an origin/,
    '$ORIGIN in quotes'
  );
  fails(
    "a A 192.0.2.1\n \$TTL 60\n",
    2,
    qr/'\$TTL' found where the record type should be/,
    'a directive after a space'
  );
};

subtest 'records that are refused' => sub {
  my $ttl = "\$TTL 60\n";
  fails("$ttl A 192.0.2.1\n", 2, qr/no record before this one/, 'no name on the first record');
  fails("$ttl\"www\" A 192.0.2.1\n", 2, qr/record name cannot have quotes/, 'a name in quotes');
  fails(
    "${ttl}w\"w\"w A 192.0.2.1\n",
    2,
    qr/record name cannot have quotes/,
    'a name with quotes inside'
  );
  fails("${ttl}www\n",        2, qr/the record has no type/,   'only a name');
  fails("${ttl}www 300 IN\n", 2, qr/the record has no type/,   'no type after TTL and class');
  fails("${ttl}www A\n",      2, qr/the A record has no data/, 'no data');
  fails("${ttl}www A ; 192.0.2.1\n",  2, qr/the A record has no data/, 'the data behind a ";"');
  fails("${ttl}www CH A 192.0.2.1\n", 2, qr/class CH is not supported, only IN/, 'class CH');
  fails("${ttl}www hs A 192.0.2.1\n", 2, qr/class hs is not supported/, 'class HS in lower case');
  fails("${ttl}www CS A 192.0.2.1\n", 2, qr/class CS is not supported/, 'class CS');
  fails("${ttl}www CLASS3 A 192.0.2.1\n", 2, qr/class CLASS3 is not supported/,
    'a class by number');
  fails(
    "${ttl}www IN IN A 192.0.2.1\n",
    2, qr/'IN' found where the record type should be/,
    'two classes'
  );
  fails(
    "${ttl}www IN CH A 192.0.2.1\n",
    2,
    qr/'CH' found where the record type should be/,
    'another class after IN'
  );
  fails(
    "${ttl}www IN CLASS3 192.0.2.1\n",
    2,
    qr/'CLASS3' found where the record type should be/,
    'a class by number after IN'
  );
  fails(
    "${ttl}www 300 600 A 192.0.2.1\n",
    2, qr/'600' found where the record type should be/,
    'two TTLs'
  );
  fails(
    "${ttl}www 300 IN 600 A 192.0.2.1\n",
    2,
    qr/'600' found where the record type should be/,
    'two TTLs around the class'
  );
  fails(
    "${ttl}www 2147483648 A 192.0.2.1\n",
    2,
    qr/'2147483648' is not a TTL/,
    'a TTL above the largest'
  );
  fails("${ttl}www 1A 192.0.2.1\n", 2, qr/'1A' is not a TTL/, 'a number glued to the type');
  fails(
    "${ttl}www A_B data\n",
    2,
    qr/'A_B' found where the record type should be/,
    'a type with an underscore'
  );
  fails(
    "${ttl}www \"A\" 192.0.2.1\n",
    2,
    qr/'"A"' found where the record type should be/,
    'a type in quotes'
  );
  fails("${ttl}www 192.0.2.1\n", 2, qr/'192.0.2.1' is not a TTL/, 'no type before the data');
  fails(
    "this is not a zone file!\n\nat all\n",
    3,
    qr/the ALL record has no data/,
    'a text that is no zone file'
  );
  fails("${ttl}t TXT \"open\n", 2, qr/quoted text is never closed/, 'what the lexer refuses');
};

subtest 'SOA records that are refused' => sub {
  my $soa = "\$TTL 60\n\@ SOA ns1 hostmaster 1 2 3 4 5\n";
  fails(
    "$soa\@ NS ns1\n\@ SOA ns1 hostmaster 6 7 8 9 10\n",
    4, qr/a zone file has only one SOA record/,
    'a second one'
  );
  fails(
    "\$TTL 60\nwww SOA ns1 hostmaster 1 2 3 4 5\n",
    2,
    qr/the SOA record is for 'www[.]example[.]com', not for/,
    'one for another name'
  );
  fails(
    "\$TTL 60\n\$ORIGIN other.test.\n\@ SOA ns1 hostmaster 1 2 3 4 5\n",
    3,
    qr/the SOA record is for 'other.test'/,
    'one for another zone'
  );
  fails(
    "\$TTL 60\n\@ SOA ns1 hostmaster 1 2 3 4\n",
    2,
    qr/an SOA record has two names and five numbers/,
    'one field short'
  );
  fails(
    "\$TTL 60\n\@ SOA ns1 hostmaster 1 2 3 4 5 6\n",
    2,
    qr/an SOA record has two names and five numbers/,
    'one field too many'
  );
  fails(
    "\$TTL 60\n\@ SOA ns1 hostmaster 1 2 3 4 never\n",
    2,
    qr/'never' is not a time for an SOA record/,
    'a word for a time'
  );
  fails(
    "\$TTL 60\n\@ SOA ns1 hostmaster 1 2 \"3\" 4 5\n",
    2,
    qr/'"3"' is not a time for an SOA record/,
    'a time in quotes'
  );
  fails(
    "\$TTL 60\n\@ SOA ns1 hostmaster 2026a 2 3 4 5\n",
    2,
    qr/an SOA record has two names and five numbers/,
    'a serial that is not a number'
  );
  fails(
    "\$TTL 60\n\@ SOA ns1 hostmaster 1h 2 3 4 5\n",
    2,
    qr/an SOA record has two names and five numbers/,
    'a serial with a unit'
  );
};

is_deeply(\@warnings, [], 'nothing warned');

done_testing;
