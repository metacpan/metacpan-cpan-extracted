use 5.014;
use warnings;

use lib 't/lib';

use JSON::PP ();
use Local::Canned;
use Test::More;

# What the record operations do with what they are given, and with answers that no server
# was recorded giving. t/64-records.t has everything a server did answer.

# A warning from the code under test is a defect: it is kept and fails the last test.
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, $_[0] };

my $ZONE    = 'example.com';
my $RECORDS = "/v2/zones/$ZONE/records";
my $SOA     = "ns1.$ZONE. hostmaster.$ZONE. 2026010101 7200 900 1209600 3600";
my @WWW     = (Name => "www.$ZONE", Type => 'A', Data => '192.0.2.1');
my @ZONE_OF = (
  { Name => $ZONE, Type => 'SOA', Data => $SOA },
  { Name => $ZONE, Type => 'NS',  Data => "ns1.$ZONE." }
);
my $DONE = [200, '2026010102'];
my $OK   = [200, 'OK'];

# Each operation, with the least it can be called with after the name of a zone.
my %LEAST = (
  add_record      => [@WWW],
  change_records  => [{@WWW}],
  records         => [],
  remove_records  => [Name => "www.$ZONE"],
  replace_records => [@WWW],
  set_records     => [@ZONE_OF],
);

# The ways to give one record that is to be kept: each takes its fields.
my %GIVING = (
  add_record      => sub { my ($dns, @fields) = @_; return $dns->add_record($ZONE, @fields) },
  change_records  => sub { my ($dns, @fields) = @_; return $dns->change_records($ZONE, {@fields}) },
  replace_records => sub { my ($dns, @fields) = @_; return $dns->replace_records($ZONE, @fields) },
  set_records     =>
    sub { my ($dns, @fields) = @_; return $dns->set_records($ZONE, @ZONE_OF, {@fields}) },
);

# Something that is not a text and reads as one: what is right as a text is still refused
# as this, so that nothing but a text or a number ever goes into a request.
{

  package Local::Worded;
  use overload q{""} => sub { return ${ $_[0] } }, fallback => 1;
}

sub worded {
  my ($text) = @_;
  return bless \$text, 'Local::Worded';
}

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

sub asked {
  my ($requests) = @_;
  return [map { $_->method . q{ } . $_->uri->path_query } @{$requests}];
}

sub form_of {
  my ($request) = @_;
  my %form = URI->new(q{?} . $request->content)->query_form;
  return \%form;
}

sub is_refused {
  my ($code, $argument, $message, $what) = @_;
  my $error = error_of($code);
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', $what);
  is($error->argument, $argument, "$what: names the argument");
  is($error->message,  $message,  "$what: says why");
  return;
}

sub is_unsupported {
  my ($code, $message, $what) = @_;
  my $error = error_of($code);
  isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', $what);
  is($error->message, $message, "$what: says what it needs");
  return;
}

sub zones {
  my ($dns) = @_;
  for my $operation (sort keys %LEAST) {
    is_refused(
      sub { $dns->$operation(undef, @{ $LEAST{$operation} }) },
      'zone',
      'The name of the zone is required',
      "$operation with no zone"
    );
    is_refused(
      sub { $dns->$operation('two words.test', @{ $LEAST{$operation} }) },
      'zone',
      q{The name of a zone has no spaces or control characters: 'two words.test'},
      "$operation with a zone that cannot be"
    );
  }
  return;
}

# What is wrong with one record is the same whichever operation it is given to.
sub fields_of_a_record {
  my ($dns)    = @_;
  my $too_long = 2**31;
  my @wrong    = (
    [[Type => 'A', Data => '192.0.2.1'], 'Name', 'A record needs a name', 'no name'],
    [[@WWW, Name => q{}], 'Name', 'A record needs a name', 'an empty name'],
    [
      [@WWW, Name => "my host.$ZONE"],
      'Name',
      "A record name cannot have spaces or line breaks: 'my host.$ZONE'",
      'a name of two words'
    ],
    [[Name => "www.$ZONE", Data => '192.0.2.1'], 'Type', 'A record needs a type', 'no type'],
    [[@WWW, Type => 'A B'], 'Type', q{'A B' cannot be a record type},   'a type that cannot be'],
    [[Name => "www.$ZONE", Type => 'A'], 'Data', 'A record needs data', 'no data'],
    [[@WWW, Data => q{ }],               'Data', 'A record needs data', 'blank data'],
    [
      [@WWW, Data => "192.0.2.1\n192.0.2.2"],
      'Data',
      'The data of a record cannot have line breaks',
      'data of two lines'
    ],
    [
      [@WWW, Comment => "one\ntwo"],
      'Comment',
      'The comment of a record cannot have line breaks',
      'a comment of two lines'
    ],
    [
      [@WWW, Class => 'IN'],
      'Class',
      q{Unknown argument 'Class'},
      'something a record does not have'
    ],
    [[@WWW, name => 'www'], 'name', q{Unknown argument 'name'}, 'a field in small letters'],
    [
      [@WWW, Name => "www.$ZONE.net"],
      'Name',
      "'www.$ZONE.net' is not a name of the zone '$ZONE': a record is named in full, as in 'www.$ZONE'",
      'a name of another zone'
    ],
    [
      [@WWW, Name => 'www'],
      'Name',
      "'www' is not a name of the zone '$ZONE': a record is named in full, as in 'www.$ZONE'",
      'a name that is not whole'
    ],
    [
      [@WWW, Name => 'www.exampleXcom'],
      'Name',
      "'www.exampleXcom' is not a name of the zone '$ZONE': a record is named in full, as in 'www.$ZONE'",
      'a name that is the zone but for its dot'
    ],
    [
      [@WWW, Name => "not$ZONE"],
      'Name',
      "'not$ZONE' is not a name of the zone '$ZONE': a record is named in full, as in 'www.$ZONE'",
      'a name that only ends as the zone does'
    ],
    [
      [@WWW, Name => "h\x{f4}te.$ZONE"],
      'Name',
      "The record name 'h\x{f4}te.$ZONE' has characters outside ASCII: "
        . q{an international name is sent in its 'xn--' form},
      'a name with letters that are not ASCII'
    ],
    [
      [Name => "www.$ZONE", Type => 'TXT', Data => "\"h\x{f4}te\""],
      'Data',
      "The data of the TXT record 'www.$ZONE' has characters outside ASCII, which no version of "
        . q{Simple DNS Plus keeps: in a text, their bytes can be written as \\DDD},
      'data with letters that are not ASCII'
    ],
  );
  push @wrong, map {
    [
      [@WWW, TTL => $_],
      'TTL', "A TTL is a whole number of seconds from 0 to 2147483647, not '$_'",
      "the TTL '$_'"
    ]
  } 'soon', -1, 1.5, q{}, '1h', $too_long;
  push @wrong, map {
    [
      [@WWW, $_ => worded('192.0.2.1')],
      $_,
      "'$_' is a text or a number, and not a reference",
      "an object for $_"
    ]
  } qw(Name Type TTL Data Comment);
  push @wrong,
    [
    [@WWW, Data => ['192.0.2.1']],
    'Data',
    q{'Data' is a text or a number, and not a reference},
    'a list for the data'
    ];

  for my $operation (sort keys %GIVING) {
    for my $case (@wrong) {
      my ($fields, $argument, $message, $what) = @{$case};
      is_refused(sub { $GIVING{$operation}->($dns, @{$fields}) },
        $argument, $message, "$operation with $what");
    }
  }
  return;
}

sub how_records_are_given {
  my ($dns)    = @_;
  my $as_pairs = 'A record is given as names and their values, such as Name and Type';
  my $as_hash  = 'Each record is given as a reference to a hash, with Name, Type and Data';
  for my $operation (qw(add_record remove_records replace_records)) {
    is_refused(sub { $dns->$operation($ZONE) }, 'record', $as_pairs, "$operation with nothing");
    is_refused(sub { $dns->$operation($ZONE, {@WWW}) },
      'record', $as_pairs, "$operation with a hash");
    is_refused(sub { $dns->$operation($ZONE, @WWW, 'Comment') },
      'record', $as_pairs, "$operation with a name and no value");
  }
  is_refused(
    sub { $dns->change_records($ZONE) },
    'changes', 'Which changes? None was given',
    'no changes'
  );
  is_refused(
    sub { $dns->set_records($ZONE) },
    'records',
    'Which records? None was given',
    'no records to set'
  );
  for my $operation (qw(change_records set_records)) {
    is_refused(sub { $dns->$operation($ZONE, @WWW) },
      'record', $as_hash, "$operation with names and values");
    is_refused(sub { $dns->$operation($ZONE, {@WWW}, [@WWW]) },
      'record', $as_hash, "$operation with a list among the hashes");
    is_refused(sub { $dns->$operation($ZONE, {@WWW}, undef) },
      'record', $as_hash, "$operation with nothing among the hashes");
  }
  is_refused(
    sub { $dns->change_records($ZONE, {@WWW}, { @WWW, Data => q{} }) },
    'Data',
    'A record needs data',
    'changes of which one cannot be'
  );
  return;
}

sub removals {
  my ($dns) = @_;
  my %removing = (
    remove_records => sub { my (@fields) = @_; return $dns->remove_records($ZONE, @fields) },
    change_records =>
      sub { my (@fields) = @_; return $dns->change_records($ZONE, { Remove => 1, @fields }) },
  );
  my @wrong = (
    [[Type => 'A'], 'Name', 'A record needs a name', 'no name'],
    [
      [Name => "www.$ZONE", Type => 'A B'],
      'Type',
      q{'A B' cannot be a record type},
      'a type that cannot be'
    ],
    [[Name => "www.$ZONE", TTL     => 60],  'TTL',     q{Unknown argument 'TTL'},     'a TTL'],
    [[Name => "www.$ZONE", Comment => 'c'], 'Comment', q{Unknown argument 'Comment'}, 'a comment'],
    [
      [Name => "www.$ZONE", Type => worded('A')],
      'Type',
      q{'Type' is a text or a number, and not a reference},
      'an object for the type'
    ],
    [
      [Name => "www.$ZONE", Data => '192.0.2.1'],
      'Type',
      'Records are removed by their data only with their type as well',
      'data and no type'
    ],
    [
      [Name => 'www', Type => 'A'],
      'Name',
      "'www' is not a name of the zone '$ZONE': a record is named in full, as in 'www.$ZONE'",
      'a name that is not whole'
    ],
    [
      [Name => $ZONE, Type => 'soa'],
      'Type',
      'The SOA record of a zone is not removed: replace_records gives the zone another',
      'the SOA record'
    ],
    [
      [Name => "sub.$ZONE", Type => 'SOA', Data => $SOA],
      'Type',
      'The SOA record of a zone is not removed: replace_records gives the zone another',
      'an SOA record of another name'
    ],
    [
      [Name => uc "$ZONE."],
      'Type',
      q{The records of the name of the zone are removed by their type: '}
        . uc($ZONE)
        . q{' has its SOA record},
      'every record of the name of the zone'
    ],
  );
  for my $way (sort keys %removing) {
    for my $case (@wrong) {
      my ($fields, $argument, $message, $what) = @{$case};
      is_refused(sub { $removing{$way}->(@{$fields}) },
        $argument, $message, "$way removing with $what");
    }
  }
  is_refused(
    sub { $dns->remove_records($ZONE, Remove => 1, Name => "www.$ZONE", Class => 'IN') },
    'Class',
    q{Unknown argument 'Class'},
    'remove_records with something a removal does not have'
  );
  return;
}

sub every_record {
  my ($dns) = @_;
  is_refused(
    sub { $dns->set_records($ZONE, {@WWW}) },
    'records',
    'A zone file needs an SOA record',
    'the records of a zone without an SOA record'
  );
  is_refused(
    sub { $dns->set_records($ZONE, @ZONE_OF, $ZONE_OF[0]) },
    'Data',
    'A zone file has only one SOA record',
    'the records of a zone with two SOA records'
  );
  is_refused(
    sub { $dns->set_records($ZONE, { %{ $ZONE_OF[0] }, Data => 'ns1 hostmaster 1' }, {@WWW}) },
    'Data',
    'An SOA record has two names and five numbers',
    'the records of a zone with an SOA record that is not one'
  );
  is_refused(
    sub { $dns->set_records($ZONE, @ZONE_OF, { @WWW, Remove => 0 }) },
    'Remove',
    q{Unknown argument 'Remove'},
    'records to set, one of them with Remove'
  );
  is_refused(
    sub {
      $dns->set_records($ZONE, @ZONE_OF,
        { Name => "www.$ZONE", Type => 'TXT', Data => '"one" ; two' });
    },
    'Data',
    "The data of the TXT record 'www.$ZONE' cannot be written in a zone file",
    'records to set, one of them with data that a zone file would cut short'
  );
  return;
}

for my $where (['the API v. 1', server_version => '6.0'], ['the API v. 2', server_version => '9.1'])
{
  my ($api, @server) = @{$where};
  subtest "what is asked for is checked before anything is sent through $api" => sub {
    my ($dns, $requests) = Local::Canned->client(['nobody is there'], @server);
    zones($dns);
    fields_of_a_record($dns);
    how_records_are_given($dns);
    removals($dns);
    every_record($dns);
    is_deeply($requests, [], 'nothing was sent');
  };
}

subtest 'what a version of the server does not keep' => sub {
  my (%client, %requests);
  ($client{$_}, $requests{$_}) = Local::Canned->client(['nobody is there'], server_version => $_)
    for qw(5.0 5.1 5.3 6.0 9.1);

  for my $operation (sort keys %GIVING) {
    my $give = $GIVING{$operation};
    is_unsupported(
      sub { $give->($client{'6.0'}, Name => "www.$ZONE", Type => 'https', Data => '1 . alpn="h2"') }
      ,
      "'HTTPS records' of '$operation' needs Simple DNS Plus 9.1",
      "$operation with a record of a type that came later"
    );
    is_unsupported(
      sub {
        $give->(
          $client{'5.3'},
          Name => "www.$ZONE",
          Type => 'CAA',
          Data => '0 issue "ca.example.net"'
        );
      },
      "'CAA records' of '$operation' needs Simple DNS Plus 6.0",
      "$operation with a CAA record on 5.3"
    );
    is_unsupported(
      sub {
        $give->(
          $client{'9.1'},
          Name => "www.$ZONE",
          Type => 'URI',
          Data => '10 1 "https://example.net/"'
        );
      },
      "'URI records' of '$operation' needs a version of Simple DNS Plus that keeps them, "
        . 'and none up to 9.1 was seen to',
      "$operation with a record of a type that no version keeps"
    );
    is_unsupported(
      sub { $give->($client{'5.3'}, @WWW, Comment => "h\x{f4}te") },
      "'a comment with characters outside ASCII' of '$operation' needs Simple DNS Plus 6.0",
      "$operation with a comment that is not ASCII on 5.3"
    );
  }
  for my $operation (qw(add_record change_records replace_records)) {
    is_unsupported(
      sub { $GIVING{$operation}->($client{'5.0'}, @WWW, Comment => 'mine') },
      "'a comment' of '$operation' needs Simple DNS Plus 5.1",
      "$operation with a comment on 5.0, which writes its own"
    );
  }

  # 5.1 has what 5.2 has, but drops a record of any of the types that came with 5.2.
  my %since_52 = (
    DHCID      => 'AAIBY2/AuCccgoJbsaxcQc9TUapptP69lOjxfNuVAA2kjEA=',
    DLV        => '12345 8 2 ' . ('0123456789abcdef' x 4),
    DS         => '12345 8 2 ' . ('0123456789abcdef' x 4),
    NSEC       => "next.$ZONE. A RRSIG NSEC",
    NSEC3      => '1 0 10 AABBCCDD 2T7B4G4VSA5SMI47K61MV5BV1A22BOJR A',
    NSEC3PARAM => '1 0 10 AABBCCDD',
  );
  for my $operation (sort keys %GIVING) {
    for my $type (sort keys %since_52) {
      is_unsupported(
        sub {
          $GIVING{$operation}
            ->($client{'5.1'}, Name => "www.$ZONE", Type => $type, Data => $since_52{$type});
        },
        "'$type records' of '$operation' needs Simple DNS Plus 5.2",
        "$operation with a $type record on 5.1"
      );
    }
  }

  # A record of a type that the server does not know, as RFC 3597 writes one.
  my @generic = (Name => "g.$ZONE", Type => 'type65534', Data => '\# 4 0A000001');
  my $needs   = 'needs a zone file, which set_records and set_zone_file send';
  for my $version (qw(6.0 9.1)) {
    my $dns        = $client{$version};
    my %one_by_one = (
      add_record      => sub { $dns->add_record($ZONE, @generic) },
      replace_records => sub { $dns->replace_records($ZONE, @generic) },
      remove_records  => sub { $dns->remove_records($ZONE, @generic) },
      change_records  => sub { $dns->change_records($ZONE, {@WWW}, {@generic}) },
    );
    for my $operation (sort keys %one_by_one) {
      is_unsupported(
        $one_by_one{$operation},
        "'the data of a TYPE65534 record' of '$operation' $needs",
        "$operation with the data of a record of a type without a name on $version"
      );
    }
    is_unsupported(
      sub { $dns->change_records($ZONE, { @generic, Remove => 1 }) },
      "'the data of a TYPE65534 record' of 'change_records' $needs",
      "a change that removes one by its data on $version"
    );
  }
  is_deeply([map { @{ $requests{$_} } } sort keys %requests], [], 'nothing was sent');
};

subtest 'records through the API v. 1' => sub {
  my $file = join q{},
    map { "$_\r\n" } (
    '$TTL 600', "\@\tIN\tSOA\tns1.$ZONE.\thostmaster.$ZONE. ( 2026010101 7200 900 1209600 3600 )",
    "\@\tNS\tns1.$ZONE.", "www\t120\tA\t192.0.2.1 ;the first",
    "\t\tAAAA\t2001:db8::1",
    );
  my ($dns, $requests) = Local::Canned->client([[200, $file]], server_version => '6.0');
  my @records = $dns->records("$ZONE.");
  is_deeply(asked($requests), ["GET /getzone?zone=$ZONE"], 'are read from the zone file');
  is_deeply(
    \@records,
    [
      { Name => $ZONE,       Type => 'SOA', TTL => 600, Data => $SOA },
      { Name => $ZONE,       Type => 'NS',  TTL => 600, Data => "ns1.$ZONE." },
      { Name => "www.$ZONE", Type => 'A', TTL => 120, Data => '192.0.2.1', Comment => 'the first' },
      { Name => "www.$ZONE", Type => 'AAAA', TTL => 600, Data => '2001:db8::1' },
    ],
    'each with its whole name, a TTL, and a comment only when it has one'
  );
};

subtest 'changes through the API v. 1' => sub {
  my ($dns, $requests) = Local::Canned->client([$OK], server_version => '6.0');
  is_deeply(
    [
      $dns->add_record(
        $ZONE,
        Name    => uc("WWW.$ZONE."),
        Type    => 'txt',
        Data    => 2026,
        TTL     => '0120',
        Comment => 7
      )
    ],
    [],
    'adding a record returns nothing'
  );
  is_deeply(asked($requests), ['POST /addrecord'], 'and is one command');
  is_deeply(
    form_of($requests->[0]),
    {
      zone    => $ZONE,
      name    => uc("WWW.$ZONE") . q{.},
      type    => 'TXT',
      data    => '2026',
      ttl     => '120',
      comment => '7'
    },
    'with the name ended by one dot, the type in capitals and the TTL as a number'
  );

  @{$requests} = ();
  is_deeply([$dns->replace_records($ZONE, @WWW)], [], 'replacing returns nothing');
  is_deeply(asked($requests), ['POST /updaterecord'], 'and is the command that does it');
  is_deeply(
    form_of($requests->[0]),
    { zone => $ZONE, name => "www.$ZONE.", type => 'A', data => '192.0.2.1' },
    'with no TTL and no comment when none was given'
  );

  @{$requests} = ();
  is_deeply([$dns->remove_records($ZONE, Name => "www.$ZONE", Type => 'a', Data => ' 192.0.2.1 ')],
    [], 'removing returns nothing');
  $dns->remove_records($ZONE, Name => "www.$ZONE", Type => 'A');
  is_deeply(
    asked($requests),
    ['POST /removerecord', 'POST /removerecord'],
    'and is the command that does it'
  );
  is_deeply(
    [map { form_of($_) } @{$requests}],
    [
      { zone => $ZONE, name => "www.$ZONE.", type => 'A', data => '192.0.2.1' },
      { zone => $ZONE, name => "www.$ZONE.", type => 'A' },
    ],
    'with the data, or without it for every record of the name and type'
  );

  @{$requests} = ();
  is_deeply(
    [
      $dns->change_records(
        $ZONE,
        { Remove => JSON::PP::true,  Name => "old.$ZONE", Type => 'A' },
        { Remove => JSON::PP::false, @WWW },
        { Remove => 0,     Name => "www.$ZONE", Type => 'AAAA', Data => '2001:db8::1' },
        { Remove => 'yes', Name => "old.$ZONE", Type => 'MX',   Data => "10 mail.$ZONE." },
      )
    ],
    [],
    'several changes return nothing'
  );
  is_deeply(
    [
      map {
        $_->uri->path . q{ } . join q{ }, @{ form_of($_) }{qw(name type)},
          form_of($_)->{data} // q{-}
      } @{$requests}
    ],
    [
      "/removerecord old.$ZONE. A -",
      "/addrecord www.$ZONE. A 192.0.2.1",
      "/addrecord www.$ZONE. AAAA 2001:db8::1",
      "/removerecord old.$ZONE. MX 10 mail.$ZONE.",
    ],
    'and are a command each, in the order they were given, removing what has a true Remove'
  );
};

subtest 'every record of a name through the API v. 1' => sub {
  my $file = join q{},
    map { "$_\r\n" } (
    '$TTL 600',
    "\@\tIN\tSOA\tns1.$ZONE.\thostmaster.$ZONE. ( 2026010101 7200 900 1209600 3600 )",
    "\@\tNS\tns1.$ZONE.",
    "WWW\tTXT\t\"one\"",
    "www\tA\t192.0.2.1",
    "www\tA\t192.0.2.2",
    "www\tAAAA\t2001:db8::1",
    "www.sub\tA\t192.0.2.3",
    "mail.www\tMX\t10 mail",
    );
  my ($dns, $requests) = Local::Canned->client([[200, $file], $OK], server_version => '6.0');
  $dns->remove_records($ZONE, Name => "Www.$ZONE");
  is_deeply(
    [
      map {
        $_->method . q{ } . $_->uri->path . q{ } . join q{ },
          map { $_ // q{-} }
          @{ form_of($_) }{qw(name type data)}
      } @{$requests}[1 .. $#{$requests}]
    ],
    [
      "POST /removerecord Www.$ZONE. A -",
      "POST /removerecord Www.$ZONE. AAAA -",
      "POST /removerecord Www.$ZONE. TXT -",
    ],
    'are removed type by type, which the command wants: the types the name has, whatever its capitals'
  );
  is(asked($requests)->[0], "GET /getzone?zone=$ZONE", 'after the zone is read for them');

  ($dns, $requests) = Local::Canned->client([[200, $file], $OK], server_version => '6.0');
  is_deeply([$dns->remove_records($ZONE, Name => "none.$ZONE")],
    [], 'a name with no records is no failure');
  is_deeply(asked($requests), ["GET /getzone?zone=$ZONE"], 'and no command is sent for it');
};

subtest 'a change that fails through the API v. 1' => sub {
  my ($dns, $requests) =
    Local::Canned->client([$OK, [406, 'Error: invalid record data'], $OK], server_version => '6.0');
  my $error = error_of(
    sub {
      $dns->change_records(
        $ZONE, {@WWW},
        { @WWW, Data => 'nothing' },
        { @WWW, Data => '192.0.2.3' }
      );
    }
  );
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'the failure');
  is($error->status, 406, 'is the one of the server');
  like($error->message, qr/invalid record data/, 'with what it said');
  is(scalar @{$requests}, 2, 'and the changes after it are not sent: the ones before it are done');
};

subtest 'every record at once through the API v. 1' => sub {
  my $status = qq{<zonestatus name="$ZONE" type="primary" suspended="false" />};
  my ($dns, $requests) = Local::Canned->client([[200, $status], $OK], server_version => '6.0');
  is_deeply([$dns->set_records($ZONE, @ZONE_OF, { @WWW, TTL => 60, Comment => 'c' })],
    [], 'returns nothing');
  is_deeply(
    asked($requests),
    ["GET /zonestatus?zone=$ZONE", 'POST /updatezone'],
    'and goes as a zone file'
  );
  is_deeply(
    [split /\r\n/, form_of($requests->[1])->{data}],
    [
      '$TTL 3600', "\@\tIN\tSOA\tns1.$ZONE. hostmaster.$ZONE. ( 2026010101 7200 900 1209600 3600 )",
      "\@\tIN\tNS\tns1.$ZONE.", "www\t60\tIN\tA\t192.0.2.1 ;c",
    ],
    'which has the records as they were given'
  );
};

subtest 'records through the API v. 2' => sub {
  my $list = qq{[{"Name":"$ZONE","Type":"NS","TTL":3600,"Data":"ns1.$ZONE.","Later":true},}
    . qq{{"Name":"www.$ZONE","Type":"A","TTL":120,"Data":"192.0.2.1","Comment":"the first"}]};
  my ($dns, $requests) = Local::Canned->client([[200, $list]], server_version => '9.1');
  my @records = $dns->records("$ZONE.");
  is_deeply(asked($requests), ["GET $RECORDS"], 'are asked for');
  is_deeply(
    \@records,
    [
      { Name => $ZONE,       Type => 'NS', TTL => 3600, Data => "ns1.$ZONE.", Later => 1 },
      { Name => "www.$ZONE", Type => 'A', TTL => 120, Data => '192.0.2.1', Comment => 'the first' },
    ],
    'and are what the server lists, with what a later version may add'
  );

  for my $answer ('{"Name":"x"}', '"none"', q{}) {
    ($dns) = Local::Canned->client([[200, $answer]], server_version => '9.1');
    my $error = error_of(sub { $dns->records($ZONE) });
    isa_ok($error, 'SimpleDNSPlus::Error::Parse', "an answer that is '$answer'");
    is($error->message, "The answer to GET $RECORDS is not a list", 'is not taken for records');
  }
};

subtest 'changes through the API v. 2' => sub {
  my ($dns, $requests) = Local::Canned->client([$DONE], server_version => '9.1');
  is_deeply(
    [
      $dns->add_record(
        $ZONE,
        Name    => uc("WWW.$ZONE."),
        Type    => 'txt',
        Data    => 2026,
        TTL     => '0120',
        Comment => 7
      )
    ],
    [],
    'adding a record returns nothing'
  );
  is_deeply(asked($requests), ["PATCH $RECORDS"], 'and is one request');
  is(
    $requests->[0]->content,
    '[{"Comment":"7","Data":"2026","Name":"' . uc("WWW.$ZONE") . '","TTL":120,"Type":"TXT"}]',
    'with the name without its last dot, the type in capitals, the TTL as a number and the rest as texts'
  );

  @{$requests} = ();
  is_deeply([$dns->replace_records($ZONE, @WWW)], [],                 'replacing returns nothing');
  is_deeply(asked($requests),                     ["PATCH $RECORDS"], 'and is one request');
  is(
    $requests->[0]->content,
    qq{[{"Name":"www.$ZONE","Remove":true,"Type":"A"},{"Data":"192.0.2.1","Name":"www.$ZONE","Type":"A"}]},
    'that removes the records of the name and type and adds the new one'
  );

  @{$requests} = ();
  is_deeply([$dns->remove_records($ZONE, Name => "www.$ZONE.")], [], 'removing returns nothing');
  $dns->remove_records($ZONE, Name => "www.$ZONE", Type => 'a');
  $dns->remove_records($ZONE, Name => "www.$ZONE", Type => 'A', Data => ' 192.0.2.1 ', Remove => 0);
  $dns->remove_records($ZONE, Name => "www.$ZONE", Type => 'TXT',    Data => 2026);
  $dns->remove_records($ZONE, Name => "www.$ZONE", Type => 'type1x', Data => 'x');
  $dns->remove_records($ZONE, Name => "www.$ZONE", Type => 'xtype1', Data => 'x');
  is_deeply(
    [map { $_->content } @{$requests}],
    [
      qq{[{"Name":"www.$ZONE","Remove":true}]},
      qq{[{"Name":"www.$ZONE","Remove":true,"Type":"A"}]},
      qq{[{"Data":"192.0.2.1","Name":"www.$ZONE","Remove":true,"Type":"A"}]},
      qq{[{"Data":"2026","Name":"www.$ZONE","Remove":true,"Type":"TXT"}]},
      qq{[{"Data":"x","Name":"www.$ZONE","Remove":true,"Type":"TYPE1X"}]},
      qq{[{"Data":"x","Name":"www.$ZONE","Remove":true,"Type":"XTYPE1"}]},
    ],
    'by name, by name and type or by name, type and data, whatever Remove says, the data as a text, and of any type but a generic one'
  );

  @{$requests} = ();
  is_deeply(
    [
      $dns->change_records(
        $ZONE,
        { Remove => JSON::PP::true,  Name => "old.$ZONE" },
        { Remove => JSON::PP::false, @WWW },
        { Remove => 0,     Name => "www.$ZONE", Type => 'AAAA', Data => '2001:db8::1', TTL => 60 },
        { Remove => 'yes', Name => "old.$ZONE", Type => 'MX',   Data => "10 mail.$ZONE." },
      )
    ],
    [],
    'several changes return nothing'
  );
  is_deeply(asked($requests), ["PATCH $RECORDS"], 'and are one request');
  is(
    $requests->[0]->content,
    qq{[{"Name":"old.$ZONE","Remove":true},}
      . qq{{"Data":"192.0.2.1","Name":"www.$ZONE","Type":"A"},}
      . qq{{"Data":"2001:db8::1","Name":"www.$ZONE","TTL":60,"Type":"AAAA"},}
      . qq{{"Data":"10 mail.$ZONE.","Name":"old.$ZONE","Remove":true,"Type":"MX"}]},
    'in the order they were given, removing what has a true Remove and adding the rest without it'
  );
};

subtest 'a change that fails through the API v. 2' => sub {
  my $refusal = 'Failed to parse patch item 2: Failed to parse record data';
  my ($dns, $requests) = Local::Canned->client([[400, $refusal]], server_version => '9.1');
  my $error = error_of(sub { $dns->change_records($ZONE, {@WWW}, { @WWW, Data => 'nothing' }) });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'the failure');
  is($error->status, 400, 'is the one of the server');
  like($error->message, qr/\Q$refusal\E/, 'with what it said');
  is(scalar @{$requests}, 1, 'to the one request');
};

subtest 'every record at once through the API v. 2' => sub {
  my ($dns, $requests) =
    Local::Canned->client([[200, '{"Type":"Primary"}'], $DONE], server_version => '9.1');
  is_deeply([$dns->set_records($ZONE, @ZONE_OF, { @WWW, TTL => 60, Comment => 'c' })],
    [], 'returns nothing');
  is_deeply(
    asked($requests),
    ["GET /v2/zones/$ZONE", "PUT /v2/zones/$ZONE/masterfile"],
    'and goes as a zone file, as it does through the other API'
  );
  is_deeply(
    [split /\r\n/, $requests->[1]->content],
    [
      '$TTL 3600', "\@\tIN\tSOA\tns1.$ZONE. hostmaster.$ZONE. ( 2026010101 7200 900 1209600 3600 )",
      "\@\tIN\tNS\tns1.$ZONE.", "www\t60\tIN\tA\t192.0.2.1 ;c",
    ],
    'which has the records as they were given'
  );

  ($dns, $requests) =
    Local::Canned->client([[200, '{"Type":"Primary"}'], $DONE], server_version => '9.1');
  $dns->set_records($ZONE, @ZONE_OF,
    { Name => "g.$ZONE", Type => 'type65534', Data => '\# 4 0A000001' });
  like(
    $requests->[1]->content,
    qr/^g\tIN\tTYPE65534\t\\# 4 0A000001\r\n\z/m,
    'a record of a type without a name goes in it, where its data is read'
  );
  $dns->remove_records($ZONE, Name => "g.$ZONE", Type => 'type65534');
  is(
    $requests->[2]->content,
    qq{[{"Name":"g.$ZONE","Remove":true,"Type":"TYPE65534"}]},
    'and is removed by its name and type, which need no data'
  );

  ($dns, $requests) = Local::Canned->client([[200, '{"Type":"Secondary","PrimaryIP":"192.0.2.9"}']],
    server_version => '9.1');
  is_refused(
    sub { $dns->set_records($ZONE, @ZONE_OF) },
    'zone',
    "The zone '$ZONE' is a secondary zone: its records come from its primary",
    'the records of a secondary zone'
  );
  is(scalar @{$requests}, 1, 'are not sent');
};

is_deeply(\@warnings, [], 'no warnings from the code under test');

done_testing;
