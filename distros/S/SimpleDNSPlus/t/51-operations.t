use 5.014;
use warnings;

use lib 't/lib';

use B ();
use Local::Canned;
use Local::Replay;
use Test::More;

use SimpleDNSPlus;
use SimpleDNSPlus::Operations;

# The table of what each server version can do, and what is done with it: supports() and
# the error for an operation a server lacks.

my @OPERATIONS = qw(
  add_record add_zone_group change_records clear_cache create_dnssec_key create_zone
  delete_dnssec_key delete_zone dnssec_ds dnssec_key dnssec_keys ip_block options plugin_state
  plugins records remove_host remove_records remove_zone_group rename_zone_group replace_records
  resume_zone
  set_ip_block set_options set_plugins set_records set_zone_file sign_zone statistics
  suspend_zone update_dnssec_key update_host update_zone zone zone_file zone_groups zone_state
  zone_versions zones
);

# What only the API v. 2 has.
my %IS_V2_ONLY = map { $_ => 1 } qw(
  create_dnssec_key delete_dnssec_key dnssec_ds dnssec_key dnssec_keys ip_block options
  plugin_state plugins set_ip_block set_options set_plugins sign_zone update_dnssec_key
);

# What came after 5.0, with the version that brought it to the API v. 1.
my %FIRST_V1_VERSION = (
  (
    map { $_ => '5.1' }
      qw(add_zone_group remove_zone_group rename_zone_group resume_zone suspend_zone zone_groups zone_state)
  ),
  zone_versions => '6.0',
);

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

sub the_table {
  is_deeply([SimpleDNSPlus::Operations->names], \@OPERATIONS, 'the operations, sorted');
  ok(SimpleDNSPlus::Operations->is_known('zones'),           'a name in it is known');
  ok(!SimpleDNSPlus::Operations->is_known('zonefile'),       'another is not');
  ok(!SimpleDNSPlus::Operations->is_known('needed_version'), 'nor is a method of the table itself');

  for my $operation (@OPERATIONS) {
    my %expected = (v1 => $FIRST_V1_VERSION{$operation}, v2 => undef);
    for my $api (grep { $_ eq 'v2' || !$IS_V2_ONLY{$operation} } qw(v1 v2)) {
      is(SimpleDNSPlus::Operations->needed_version($operation, $api),
        $expected{$api}, "$operation through $api needs " . ($expected{$api} // 'only that API'));
    }
    is(SimpleDNSPlus::Operations->is_in_api($operation, 'v2'), 1, "$operation is in the API v. 2");
    is(
      SimpleDNSPlus::Operations->is_in_api($operation, 'v1'),
      $IS_V2_ONLY{$operation} ? 0 : 1,
      "$operation in the API v. 1, or not"
    );
  }
  return;
}

subtest 'the table' => \&the_table;

subtest 'declaring operations' => sub {
  my $error =
    eval { SimpleDNSPlus::Operations->declare(zones => { v1 => '5.0', v2 => '8.0' }); 1 }
    ? undef
    : $@;
  like(
    $error,
    qr/\AThe operation 'zones' is declared twice at /,
    'one that is there already is refused'
  );

  my %first = (v1 => '6.0', v2 => '8.0');
  SimpleDNSPlus::Operations->declare(only_in_this_test => \%first);
  $first{v1} = '9.9';
  is(
    SimpleDNSPlus::Operations->needed_version('only_in_this_test', 'v1'),
    '6.0',
    'the table keeps what it was given, whatever becomes of it'
  );
};

sub ways_of_every_operation {
  for my $operation (@OPERATIONS) {
    can_ok('SimpleDNSPlus', $operation, "_v2_$operation");
    is(
      SimpleDNSPlus->can("_v1_$operation") ? 1 : 0,
      $IS_V2_ONLY{$operation}              ? 0 : 1,
      "$operation through the API v. 1, or not"
    );
  }
  return;
}

subtest 'every operation can be asked for, in each way it has' => \&ways_of_every_operation;

sub one_api_alone {
  SimpleDNSPlus::Operations->declare(only_in_v1_in_this_test => { v1 => '5.2' });
  ok(!SimpleDNSPlus::Operations->is_in_api('only_in_v1_in_this_test', 'v2'), 'can be declared');

  my ($old,    $old_requests) = Local::Canned->client(['nobody is there'], server_version => '6.0');
  my ($forced, $forced_requests) =
    Local::Canned->client(['nobody is there'], server_version => '9.1', api => 'v1');
  my ($new, $new_requests) = Local::Canned->client(['nobody is there'], server_version => '9.1');
  my %client = ('before the API v. 2' => $old, 'told to use the API v. 1' => $forced);
  for my $which (sort keys %client) {
    my $dns = $client{$which};
    is($dns->supports('options'), 0, "a client $which does not support what only v. 2 has");
    my $error = error_of(sub { $dns->options });
    isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', 'and asking anyway');
    is($error->operation, 'options', 'names the operation');
    is(
      $error->message,
      q{'options' is only in the API v. 2 of Simple DNS Plus},
      'and says where it is'
    );
  }
  is($forced->supports('statistics'),           1, 'what both have is still there');
  is($old->supports('only_in_v1_in_this_test'), 1, 'what only v. 1 has is there through v. 1');
  is($new->supports('only_in_v1_in_this_test'), 0, 'and is not through v. 2');
  is($new->supports('options'),                 1, 'where what only v. 2 has is');
  is(@{$old_requests} + @{$forced_requests} + @{$new_requests},
    0, 'nothing was asked for any of this');
  return;
}

subtest 'an operation that one API alone has' => \&one_api_alone;

# The operations are in classes of their own that SimpleDNSPlus is made of, and a name that
# two of them had would be the one of whichever comes first.
sub subs_defined_in {
  my ($class) = @_;
  my $stash = \%main::;
  $stash = \%{ $stash->{"${_}::"} } for split /::/, $class;
  my @names;
  for my $name (sort keys %{$stash}) {

    # Perl keeps a sub that nothing has looked up by name yet without a glob around it.
    my $entry = $stash->{$name};
    my $code  = ref $entry eq 'CODE' ? $entry : ref \$entry eq 'GLOB' ? *{$entry}{CODE} : undef;
    push @names, $name if $code && B::svref_2object($code)->GV->STASH->NAME eq $class;
  }
  return @names;
}

subtest 'the classes of the operations' => sub {
  my @classes = @SimpleDNSPlus::ISA;
  is(scalar(grep { !/\ASimpleDNSPlus::Operations::\w+\z/ } @classes),
    0, 'are what SimpleDNSPlus is made of');
  ok(scalar(grep { $_ eq 'SimpleDNSPlus::Operations::Zones' } @classes),
    'with the one of the zones among them');

  my %defined_in;
  for my $class ('SimpleDNSPlus', @classes) {
    push @{ $defined_in{$_} }, $class for subs_defined_in($class);
  }
  ok($defined_in{zones} && $defined_in{_perform}, 'their methods were found');
  my @twice = grep { @{ $defined_in{$_} } > 1 } sort keys %defined_in;
  is_deeply([map { "$_ in @{ $defined_in{$_} }" } @twice], [], 'no name is defined in two of them');
};

subtest 'supports, on every recorded server' => sub {
  for my $name (qw(5.0 5.1 5.2 5.3 6.0 8.0 9.1)) {
    my $dns    = Local::Replay->new(server => $name)->client;
    my $has_v2 = $name =~ /\A[89]/;
    for my $operation (@OPERATIONS) {
      my $expected = $has_v2 || $name >= ($FIRST_V1_VERSION{$operation} // 0) ? 1 : 0;
      $expected = 0 if $IS_V2_ONLY{$operation} && !$has_v2;
      is($dns->supports($operation), $expected, "$name: $operation " . ($expected ? 'yes' : 'no'));
    }
  }
};

# The tests of each area replay the recordings that are there, so one that is missing would
# go unnoticed. 8.0 is the one server with both APIs, and has to have them all.
subtest 'the server with both APIs has a recording of every area through each' => sub {
  my @areas = qw(
    dnssec-v2 hosts-v1 hosts-v2 records-v1 records-v2 server-v1 server-v2 zone-files-v1 zone-files-v2
    zone-groups-v1 zone-groups-v2 zone-versions-v1 zone-versions-v2 zones-v1 zones-v2
  );
  my @recorded = sort map { /-module-(.+)[.]json\z/ } glob 't/fixtures/capture/8.0/*-module-*.json';
  is_deeply(\@recorded, \@areas, 'the module at work on each area');
};

subtest 'supports asks the server only for what it has to know' => sub {
  my $replay = Local::Replay->new(server => '8.0');
  my $dns    = $replay->client(api => 'v1');
  ok($dns->supports('zones'), 'every server with the stated API has the operation');
  is(scalar($replay->requests), 0, 'so nothing is asked');
  ok($dns->supports('zone_groups'), 'another depends on the version');
  is(scalar($replay->requests), 1, 'which is asked for');

  my ($stated, $requests) = Local::Canned->client(['nobody is there'], server_version => '5.0');
  ok(!$stated->supports('zone_groups'), 'a stated version answers by itself');
  is(scalar @{$requests}, 0, 'with nothing asked');
};

subtest 'supports wants the name of an operation' => sub {
  my ($dns) = Local::Canned->client(['nobody is there'], server_version => '8.0');
  my $error = error_of(sub { $dns->supports('zonefile') });
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'an unknown name');
  is($error->argument, 'operation',                         'names the argument');
  is($error->message,  q{There is no operation 'zonefile'}, 'and says so');

  $error = error_of(sub { $dns->supports });
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', 'no name');
  my ($listed) = $error->message =~ /\AWhich operation[?] They are: (.*)\z/;
  is_deeply([split /, /, $listed], [SimpleDNSPlus::Operations->names], 'lists them');
};

subtest 'an operation the server does not have' => sub {
  my $replay = Local::Replay->new(server => '5.0');
  my $dns    = $replay->client;
  my $error  = error_of(sub { $dns->zone_groups });
  my $line   = __LINE__ - 1;
  isa_ok($error, 'SimpleDNSPlus::Error::Unsupported');
  is($error->operation,      'zone_groups', 'names the operation');
  is($error->server_version, '5.0.125.0',   'and the version of the server');
  is(
    $error->message,
    q{'zone_groups' is not available on Simple DNS Plus 5.0.125.0},
    'in its message too'
  );
  is($error->line, $line, 'at the line that asked');
  is_deeply([map { $_->uri->path } $replay->requests],
    ['/v2/statistics'], 'and the server was not asked for it');

  for my $operation (qw(zone_state suspend_zone resume_zone)) {
    my $refused = error_of(sub { $dns->$operation('example.com') });
    isa_ok($refused, 'SimpleDNSPlus::Error::Unsupported', "$operation on the same server");
    is($refused->operation, $operation, 'names the operation');
  }
  my %change = (
    add_zone_group    => sub { $dns->add_zone_group('Customers') },
    rename_zone_group => sub { $dns->rename_zone_group(1, 'Customers') },
    remove_zone_group => sub { $dns->remove_zone_group(1) },
  );
  for my $operation (sort keys %change) {
    my $refused = error_of($change{$operation});
    isa_ok($refused, 'SimpleDNSPlus::Error::Unsupported', "$operation on the same server");
    is($refused->operation, $operation, 'names the operation');
  }
  is(scalar($replay->requests), 1, 'and none of them is sent');
};

done_testing;
