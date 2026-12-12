use 5.014;
use warnings;

use lib 't/lib';

use JSON::PP ();
use Local::Replay;
use Test::More;

# Reading and changing the records of a zone, against what each server answered when the
# module itself asked. tools/lib/Capture/Module/Records.pm made the recording, and this
# makes the same calls in the same order: a step added, removed or moved there has to be
# here too.

my $ZONE    = 'capture-module-records.test';
my $UNKNOWN = 'capture-module-norecords.test';
my $SOA     = "ns1.$ZONE. hostmaster.$ZONE.";
my $FILE    = join q{}, map { "$_\r\n" } '$TTL 3600',
  "\@\tIN\tSOA\t$SOA ( 2026010101 7200 900 1209600 3600 )",
  "\@\tIN\tNS\tns1.$ZONE.", "ns1\tIN\tA\t192.0.2.1";
my $NEW_SOA = "$SOA 2030010101 7200 900 1209600 3600";
my $RECORDS = "/v2/zones/$ZONE/records";

# What a record gets for a TTL when it is added with none: the one of the zone file through
# the API v. 1, and the one the server has for the zone through the API v. 2.
my %WAY = (
  v1 => { file => 60, ttl => 3600,  refused => 406, read => "GET /getzone?zone=$ZONE" },
  v2 => { file => 61, ttl => 10800, refused => 400, read => "GET $RECORDS" },
);

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

# What was asked of the server since the last time this was called.
sub asked_since {
  my ($replay, $mark) = @_;
  my @requests = $replay->requests;
  my @new      = @requests[${$mark} .. $#requests];
  ${$mark} = @requests;
  return [map { $_->method . q{ } . $_->uri->path_query } @new];
}

# What the last requests carried: the fields of a form, or what a JSON body holds.
sub sent {
  my ($replay, $count) = @_;
  my @requests = ($replay->requests)[-$count .. -1];
  my @sent =
    map { $_->content =~ /\A\[/ ? @{ JSON::PP->new->utf8->decode($_->content) } : form($_) }
    @requests;
  return \@sent;
}

sub form {
  my ($request) = @_;
  my %field = map { s/%([[:xdigit:]]{2})/chr hex $1/egr } map { split /=/, $_, 2 } split /&/,
    $request->content;
  return \%field;
}

# Records as lines that can be told apart at a glance, without the NS record that every
# list has.
sub lines_of {
  my (@records) = @_;
  my @lines =
    sort map { join q{ }, @{$_}{qw(Name Type TTL Data)} } grep { $_->{Type} ne 'NS' } @records;
  return \@lines;
}

# The same for what is expected, where a name of one word is one of the zone.
sub lines {
  my (@lines) = @_;
  return [sort map { s/\A([^.\s]+) /$1.$ZONE /r } @lines];
}

sub is_passed_on {
  my ($code, $status, $said, $what) = @_;
  my $error = error_of($code);
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', $what);
  is($error->status, $status, "$what: with the server's own $status");
  like($error->message, $said, "$what: and what it said");
  return;
}

sub a_zone {
  my ($context) = @_;
  my ($dns, $asked) = @{$context}{qw(dns asked)};
  $dns->set_zone_file($ZONE, $FILE);
  $asked->();
  my @records = $dns->records($ZONE);
  is_deeply($asked->(), [$context->{way}{read}], 'the records are one request');
  is_deeply(
    \@records,
    [
      {
        Name => $ZONE,
        Type => 'SOA',
        TTL  => 3600,
        Data => "$SOA 2026010101 7200 900 1209600 3600"
      },
      { Name => $ZONE,       Type => 'NS', TTL => 3600, Data => "ns1.$ZONE." },
      { Name => "ns1.$ZONE", Type => 'A',  TTL => 3600, Data => '192.0.2.1' },
    ],
    'and are given with their full names and their TTL, whichever API they came through'
  );
  return;
}

sub additions {
  my ($context) = @_;
  my ($dns, $replay, $asked, $way, $api) = @{$context}{qw(dns replay asked way api)};
  is($dns->add_record($ZONE, Name => "www.$ZONE", Type => 'a', Data => '192.0.2.10'),
    undef, 'a record is added');
  is_deeply(
    $asked->(),
    [$api eq 'v1' ? 'POST /addrecord' : "PATCH $RECORDS"],
    'with one request, in the way of the API'
  );
  my %sent = (
    v1 => { zone => $ZONE, name => "www.$ZONE.", type => 'A', data => '192.0.2.10' },
    v2 => { Name => "www.$ZONE", Type => 'A', Data => '192.0.2.10' },
  );
  is_deeply(sent($replay, 1), [$sent{$api}], 'which has the whole name and the type in capitals');

  my @noted = (Name => "www.$ZONE.", Type => 'A', Data => '192.0.2.11', Comment => 'second');
  if ($context->{has_more}) {
    $dns->add_record($ZONE, @noted);
    my %with_more = (
      v1 => { %{ $sent{v1} }, data => '192.0.2.11', comment => 'second' },
      v2 => { %{ $sent{v2} }, Data => '192.0.2.11', Comment => 'second' },
    );
    is_deeply(sent($replay, 1), [$with_more{$api}], 'a comment goes with a record');
  }
  else {
    my $error = error_of(sub { $dns->add_record($ZONE, @noted) });
    isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', 'a comment with a record on 5.0');
    is(
      $error->message,
      q{'a comment' of 'add_record' needs Simple DNS Plus 5.2},
      'says what it needs'
    );
  }
  $dns->add_record($ZONE, Name => "ttl.$ZONE", Type => 'A', Data => '192.0.2.12', TTL => 120);
  like(($replay->requests)[-1]->content,
    qr/"TTL":120\b|\bttl=120\b/, 'a TTL goes with a record, as a number');
  $dns->add_record($ZONE, Name => $ZONE, Type => 'TXT', Data => '"at the top"');

  $asked->();
  is_passed_on(
    sub { $dns->add_record($ZONE, Name => "www.$ZONE", Type => 'A', Data => '192.0.2.10') },
    $way->{refused},
    qr/Record already exists|conflicts with existing/,
    'a record that is there'
  );
  is_passed_on(
    sub { $dns->add_record($ZONE, Name => "bad.$ZONE", Type => 'A', Data => 'nothing') },
    $way->{refused},
    qr/invalid record data|Failed to parse record data/,
    'a record with data that cannot be'
  );
  is(scalar @{ $asked->() }, 2, 'each of which the server was asked for');

  my @records    = $dns->records($ZONE);
  my @other_line = $context->{has_more} ? ("www A $way->{ttl} 192.0.2.11") : ();
  is_deeply(
    lines_of(@records),
    lines(
      "$ZONE SOA 3600 $SOA " . soa_serial(@records) . ' 7200 900 1209600 3600',
      "$ZONE TXT $way->{ttl} \"at the top\"",
      'ns1 A 3600 192.0.2.1',
      'ttl A 120 192.0.2.12',
      "www A $way->{ttl} 192.0.2.10",
      @other_line,
    ),
    'the zone has what was added, with the TTL of the zone where none was given'
  );
  comments_after_adding($context, @records);
  return;
}

sub soa_serial {
  my (@records) = @_;
  my ($soa)     = grep { $_->{Type} eq 'SOA' } @records;
  return (split q{ }, $soa->{Data})[2];
}

# 5.0 writes a comment of its own on every record that a command adds.
sub comments_after_adding {
  my ($context, @records) = @_;
  my %comment = map { $_->{Data} => $_->{Comment} } grep { $_->{Type} eq 'A' } @records;
  if ($context->{has_more}) {
    is_deeply(
      \%comment,
      {
        '192.0.2.1'  => undef,
        '192.0.2.10' => undef,
        '192.0.2.11' => 'second',
        '192.0.2.12' => undef
      },
      'and the comment that was given, on the record it was given for'
    );
    ok(!grep({ exists $_->{Comment} && !defined $_->{Comment} } @records),
      'a record with no comment has no Comment');
    return;
  }
  like(
    $comment{'192.0.2.10'},
    qr/\AAdded via HTTP API at /,
    'with the comment that 5.0 writes on what a command adds'
  );
  is($comment{'192.0.2.1'}, undef, 'and none on what came in the zone file');
  return;
}

sub replacements {
  my ($context) = @_;
  my ($dns, $replay, $asked, $way, $api) = @{$context}{qw(dns replay asked way api)};
  my @comment = $context->{has_more} ? (Comment => 'only') : ();
  $asked->();
  is(
    $dns->replace_records(
      $ZONE,
      Name => "www.$ZONE",
      Type => 'A',
      Data => '192.0.2.20',
      TTL  => 300,
      @comment
    ),
    undef,
    'the records of a name and type are replaced'
  );
  is_deeply(
    $asked->(),
    [$api eq 'v1' ? 'POST /updaterecord' : "PATCH $RECORDS"],
    'with one request, in the way of the API'
  );
  if ($api eq 'v2') {
    my $items = sent($replay, 1);
    ok(JSON::PP::is_bool($items->[0]{Remove}) && $items->[0]{Remove}, 'which first removes');
    delete $items->[0]{Remove};
    is_deeply(
      $items,
      [
        { Name => "www.$ZONE", Type => 'A' },
        { Name => "www.$ZONE", Type => 'A', Data => '192.0.2.20', TTL => 300, Comment => 'only' }
      ],
      'every record of the name and type, and then adds the one'
    );
  }
  $dns->replace_records($ZONE, Name => "new.$ZONE", Type => 'AAAA', Data => '2001:db8::1');
  $dns->replace_records($ZONE, Name => $ZONE, Type => 'SOA', Data => $NEW_SOA, TTL => 3600);

  my @records = $dns->records($ZONE);
  is_deeply(
    lines_of(@records),
    lines(
      "$ZONE SOA 3600 $NEW_SOA",
      "$ZONE TXT $way->{ttl} \"at the top\"",
      "new AAAA $way->{ttl} 2001:db8::1",
      'ns1 A 3600 192.0.2.1',
      'ttl A 120 192.0.2.12',
      'www A 300 192.0.2.20',
    ),
    'one record is left where there were two, one is made where there was none, and the zone has its new SOA'
  );
  my ($www) = grep { $_->{Name} eq "www.$ZONE" } @records;
  is($www->{Comment}, 'only', 'with its comment') if $context->{has_more};
  return;
}

sub changes {
  my ($context) = @_;
  my ($dns, $replay, $asked, $way, $api) = @{$context}{qw(dns replay asked way api)};
  my @several = (
    { Name   => "a.$ZONE", Type => 'A',         Data => '192.0.2.31' },
    { Name   => "a.$ZONE", Type => 'AAAA',      Data => '2001:db8::31' },
    { Name   => "a.$ZONE", Type => 'TXT',       Data => '"a"' },
    { Remove => 1,         Name => "new.$ZONE", Type => 'AAAA' },
  );
  $asked->();
  is($dns->change_records($ZONE, @several), undef, 'several changes are made');
  my %asked = (
    v1 => ['POST /addrecord', 'POST /addrecord', 'POST /addrecord', 'POST /removerecord'],
    v2 => ["PATCH $RECORDS"],
  );
  is_deeply($asked->(), $asked{$api},
    'one by one in their order through the API v. 1, and at once through v. 2');
  is(scalar @{ sent($replay, scalar @{ $asked{$api} }) }, 4, 'all four of them');

  is_passed_on(
    sub {
      $dns->change_records(
        $ZONE,
        { Name => "good.$ZONE", Type => 'A', Data => '192.0.2.40' },
        { Name => "bad.$ZONE",  Type => 'A', Data => 'nothing' },
      );
    },
    $way->{refused},
    qr/invalid record data|patch item 2: Failed to parse/,
    'a good change and a bad one'
  );

  # The one thing in which the two APIs cannot be made to agree.
  my @good    = $api eq 'v1' ? ("good A $way->{ttl} 192.0.2.40") : ();
  my @records = $dns->records($ZONE);
  is_deeply(
    lines_of(@records),
    lines(
      "$ZONE SOA 3600 $SOA " . soa_serial(@records) . ' 7200 900 1209600 3600',
      "$ZONE TXT $way->{ttl} \"at the top\"",
      "a A $way->{ttl} 192.0.2.31",
      "a AAAA $way->{ttl} 2001:db8::31",
      "a TXT $way->{ttl} \"a\"",
      @good,
      'ns1 A 3600 192.0.2.1',
      'ttl A 120 192.0.2.12',
      'www A 300 192.0.2.20',
    ),
    $api eq 'v1'
    ? 'through the API v. 1 the good one stays done'
    : 'through the API v. 2 neither is made'
  );
  return;
}

sub removals {
  my ($context) = @_;
  my ($dns, $replay, $asked, $way, $api) = @{$context}{qw(dns replay asked way api)};
  $asked->();
  is($dns->remove_records($ZONE, Name => "a.$ZONE", Type => 'A', Data => '192.0.2.31'),
    undef, 'a record is removed by its data');
  my %by_data = (
    v1 => { zone   => $ZONE,          name => "a.$ZONE.", type => 'A', data => '192.0.2.31' },
    v2 => { Remove => JSON::PP::true, Name => "a.$ZONE",  Type => 'A', Data => '192.0.2.31' },
  );
  is_deeply(sent($replay, 1), [$by_data{$api}], 'which is all that is named');

  $asked->();
  $dns->remove_records($ZONE, Name => "A.$ZONE");
  my %by_name = (
    v1 => [$way->{read}, 'POST /removerecord', 'POST /removerecord'],
    v2 => ["PATCH $RECORDS"],
  );
  is_deeply($asked->(), $by_name{$api},
    'every record of a name is removed: type by type through the API v. 1, after a look');
  is_deeply([map { $_->{type} } @{ sent($replay, 2) }],
    [qw(AAAA TXT)], 'for the types that the name has')
    if $api eq 'v1';

  $dns->remove_records($ZONE, Name => "none.$ZONE");
  is_deeply(
    $asked->(),
    [$api eq 'v1' ? $way->{read} : "PATCH $RECORDS"],
    'a name that has no records is no error, and no command through the API v. 1'
  );

  $dns->remove_records($ZONE, Name => $ZONE, Type => 'txt');
  is(sent($replay, 1)->[0]{ $api eq 'v1' ? 'type' : 'Type' }, 'TXT', 'a type is sent in capitals');
  is($dns->remove_records($ZONE, Name => "none.$ZONE", Type => 'A', Data => '192.0.2.250'),
    undef, 'a record that is not there is no error');

  my @good    = $api eq 'v1' ? ("good A $way->{ttl} 192.0.2.40") : ();
  my @records = $dns->records($ZONE);
  is_deeply(
    lines_of(@records),
    lines(
      "$ZONE SOA 3600 $SOA " . soa_serial(@records) . ' 7200 900 1209600 3600',
      @good,
      'ns1 A 3600 192.0.2.1',
      'ttl A 120 192.0.2.12',
      'www A 300 192.0.2.20',
    ),
    'what was removed is gone, and nothing else'
  );
  return;
}

sub all_at_once {
  my ($context) = @_;
  my ($dns, $replay, $asked, $api) = @{$context}{qw(dns replay asked api)};
  my @kept = grep { $_->{Name} !~ /\A(?:www|good)[.]/ } $dns->records($ZONE);
  $asked->();
  is($dns->set_records($ZONE, @kept, { Name => "set.$ZONE", Type => 'A', Data => '192.0.2.50' }),
    undef, 'every record of the zone is given at once');
  my %sending = (v1 => 'POST /updatezone', v2 => "PUT /v2/zones/$ZONE/masterfile");
  is($asked->()->[-1], $sending{$api}, 'as a zone file, through both APIs');

  my @records = $dns->records($ZONE);
  is_deeply(
    lines_of(@records),
    lines(
      "$ZONE SOA 3600 $SOA " . soa_serial(@records) . ' 7200 900 1209600 3600',
      'ns1 A 3600 192.0.2.1',
      'set A 3600 192.0.2.50',
      'ttl A 120 192.0.2.12',
    ),
    'and the zone has those records and no other'
  );
  return;
}

sub a_zone_that_is_not_there {
  my ($context) = @_;
  my ($dns, $api) = @{$context}{qw(dns api)};
  is_passed_on(
    sub { $dns->records($UNKNOWN) },
    404,
    qr/Not Found|Zone not found/i,
    'the records of a zone that is not there'
  );
  is_passed_on(
    sub { $dns->add_record($UNKNOWN, Name => "www.$UNKNOWN", Type => 'A', Data => '192.0.2.1') },
    $api eq 'v1' ? 406 : 404,
    qr/zone does not exist|Zone not found/,
    'a record for a zone that is not there'
  );
  return;
}

sub a_suspended_zone {
  my ($context) = @_;
  my ($dns, $asked, $way, $api) = @{$context}{qw(dns asked way api)};
  my @before = $dns->records($ZONE);
  $dns->suspend_zone($ZONE);
  $asked->();
  my @suspended = $dns->records($ZONE);
  is_deeply($asked->(), [$way->{read}],
    'the records of a suspended zone are read as those of any other');
  is_deeply(\@suspended, \@before, 'and are the ones it had');

  $dns->add_record($ZONE, Name => "idle.$ZONE", Type => 'A', Data => '192.0.2.60');
  is_deeply(
    [grep { /\Aidle/ } @{ lines_of($dns->records($ZONE)) }],
    ["idle.$ZONE A $way->{ttl} 192.0.2.60"],
    'a record is added to it all the same'
  );
  return;
}

sub run {
  my ($name, $api) = @_;
  my $replay  = Local::Replay->new(server => $name, group => "module-records-$api");
  my $dns     = $replay->client(api => $api);
  my $mark    = 0;
  my %context = (
    dns      => $dns,
    replay   => $replay,
    api      => $api,
    way      => $WAY{$api},
    asked    => sub { return asked_since($replay, \$mark) },
    has_more => $dns->supports('suspend_zone'),
  );

  a_zone(\%context);
  additions(\%context);
  replacements(\%context);
  changes(\%context);
  removals(\%context);
  all_at_once(\%context);
  a_zone_that_is_not_there(\%context);
  a_suspended_zone(\%context) if $context{has_more};
  $dns->delete_zone($ZONE);
  is_deeply([$replay->unanswered], [], 'every request was one the server was recorded answering');
  return;
}

# 8.0 has both APIs, and a recording of each.
for my $api (qw(v1 v2)) {
  my $recording = "$WAY{$api}{file}-module-records-$api.json";
  for my $name (grep { -e "t/fixtures/capture/$_/$recording" } Local::Replay->servers) {
    subtest "through the API $api of $name" => sub { run($name, $api) };
  }
}

done_testing;
