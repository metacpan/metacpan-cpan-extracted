use 5.014;
use warnings;

use lib 't/lib';

use JSON::PP ();
use Local::Canned;
use Test::More;

# What the operations on the server itself do with what they are given, and with answers
# that no server was recorded giving. t/60-server.t has everything the servers did answer.

# A warning from the code under test is a defect: it is kept and fails the last test.
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, $_[0] };

my $OPTIONS = [
  200,
  '{"General_Name":"ns1","General_TrayBar":true,"Log_ActiveLog_Lines":100,'
    . '"HTTPAPI_Auth":1,"HTTPAPI_Password":"stored","HTTP_Proxy":"",'
    . '"DNS_Recursion_Allow":{"Match":"Any"},'
    . '"DNS_RespFilter_Remove":["10.0.0.0/8"]}'
];
my $BLOCKING = [
  200,
  '{"AutoBlock":{"Enabled":false,"MaxReqs":250,"Mode":"RateLimit"},"Blocked":["192.0.2.9"],'
    . '"Trusted":[],"Later":{"Added":true}}'
];
my $PLUGINS = [200, '{"Instances":[{"ID":"a","Enabled":true,"Config":{"Port":8}}],"LocalZones":0}'];
my $DONE    = [204, q{}];
my $GUID    = '0f8fad5b-d9cb-469f-a165-70867728950e';

my @V2_ONLY = qw(ip_block options plugin_state plugins set_ip_block set_options set_plugins);

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

sub asked {
  my ($requests) = @_;
  return [map { $_->method . q{ } . $_->uri->path_query } @{$requests}];
}

sub sent {
  my ($request) = @_;
  return JSON::PP->new->utf8->decode($request->content);
}

sub is_refused {
  my ($code, $argument, $message, $what) = @_;
  my $error = error_of($code);
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid', $what);
  is($error->argument, $argument, "$what: names the argument");
  is($error->message,  $message,  "$what: says why");
  return;
}

subtest 'what is asked for is checked before anything is sent' => sub {
  my ($dns, $requests) = Local::Canned->client([$OPTIONS], server_version => '9.1');
  my %change_of = (
    'option'              => sub { $dns->set_options(@_) },
    'IP blocking setting' => sub { $dns->set_ip_block(@_) },
    'plug-in setting'     => sub { $dns->set_plugins(@_) },
  );
  for my $what (sort keys %change_of) {
    is_refused(
      sub { $change_of{$what}->() },
      'changes', "Which ${what}s? None was given",
      "no $what"
    );
    is_refused(
      sub { $change_of{$what}->('Name') },
      'changes',
      "Each $what is a name and its value",
      "a $what with no value"
    );
  }

  is_refused(
    sub { $dns->plugin_state },
    'id', 'The ID of the plug-in instance is required',
    'no plug-in'
  );
  for my $id ('first', q{}, "$GUID/../x", "$GUID\n", "x$GUID", "..%2F$GUID") {
    is_refused(
      sub { $dns->plugin_state($id) },
      'id',
      "The ID of a plug-in instance is a GUID: '$id'",
      "a plug-in called '$id'"
    );
  }
  isa_ok(
    error_of(sub { $dns->plugin_state([$GUID]) }),
    'SimpleDNSPlus::Error::Invalid',
    'a reference for a plug-in'
  );
  is_deeply($requests, [], 'nothing was sent');
};

subtest 'what only the API v. 2 has' => sub {
  my ($dns, $requests) = Local::Canned->client(['nobody is there'], server_version => '6.0');
  for my $operation (@V2_ONLY) {
    my @arguments =
      $operation eq 'plugin_state' ? ($GUID) : $operation =~ /\Aset_/ ? (Name => 1) : ();
    my $error = error_of(sub { $dns->$operation(@arguments) });
    isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', "$operation on a server before it");
    is($error->operation,      $operation, 'names the operation');
    is($error->server_version, '6.0',      'and the version');
  }
  is_deeply($requests, [], 'nothing was sent');
};

subtest 'v1: statistics from an answer that is not all there' => sub {
  my $xml =
      '<status><section id="general" text="General Status">'
    . '<item id="state" text="Current state" value="1" valueText="Running" />'
    . '<item id="load" text="Load" value="0.5" /><item id="new" text="New" />'
    . '<item id="low" text="Low" value="-3" /></section><section id="empty" text="Empty" /></status>';
  my ($dns, $requests) = Local::Canned->client([[200, $xml]], server_version => '5.0');
  is_deeply(
    $dns->statistics,
    {
      Sections => [
        {
          ID    => 'general',
          Text  => 'General Status',
          Items => [
            { ID => 'state', Text => 'Current state', Value => 1, ValueText => 'Running' },
            { ID => 'load',  Text => 'Load', Value => '0.5' },
            { ID => 'new',   Text => 'New',  Value => undef },
            { ID => 'low',   Text => 'Low',  Value => -3 },
          ],
        },
        { ID => 'empty', Text => 'Empty', Items => [] },
      ],
    },
    'a value that is not a whole number is given as it came, and one that is missing as none'
  );
  is_deeply(asked($requests), ['GET /status?format=xml'], 'from one request');
  is(
    JSON::PP->new->encode([map { $_->{Value} } @{ $dns->statistics->{Sections}[0]{Items} }]),
    '[1,"0.5",null,-3]',
    'whole numbers are numbers, below zero too, and nothing else is'
  );

  my ($broken) =
    Local::Canned->client([[200, 'Simple DNS Plus - Status']], server_version => '5.0');
  isa_ok(error_of(sub { $broken->statistics }),
    'SimpleDNSPlus::Error::Parse', 'an answer that is not XML');
};

subtest 'v2: what is read is given with 1 and 0' => sub {
  my %answer = (options => $OPTIONS, ip_block => $BLOCKING, plugins => $PLUGINS);
  my %path   = (options => 'options', ip_block => 'ipblock', plugins => 'plugins');
  for my $operation (sort keys %answer) {
    my ($dns, $requests) = Local::Canned->client([$answer{$operation}], server_version => '9.1');
    my $read = $dns->$operation;
    is_deeply(asked($requests), ["GET /v2/$path{$operation}"], "$operation is one request");
    my $json = JSON::PP->new->canonical->encode($read);
    unlike($json, qr/true|false/, 'and has nothing that JSON would write as true or false');

    my ($broken) = Local::Canned->client([[200, '[]']], server_version => '9.1');
    is(
      error_of(sub { $broken->$operation })->message,
      "The answer to GET /v2/$path{$operation} is not an object",
      'an answer that is not an object'
    );
  }
  my ($dns) = Local::Canned->client([$OPTIONS], server_version => '9.1');
  is($dns->options->{HTTPAPI_Password},
    'stored', 'a stored password is given as the server gives it');

  my $later = [200, '{"Sections":[{"ID":"general","Items":[],"Live":true}],"Paused":false}'];
  ($dns) = Local::Canned->client([$later], server_version => '9.1');
  is(
    JSON::PP->new->canonical->encode($dns->statistics),
    '{"Paused":0,"Sections":[{"ID":"general","Items":[],"Live":1}]}',
    'statistics too, should a later server have true or false in them'
  );

  my ($plugin, $requests) = Local::Canned->client([[200, '{"Count":1}']], server_version => '9.1');
  is($plugin->plugin_state(uc $GUID),
    '{"Count":1}', 'the state of a plug-in is the text it came as');
  is_deeply(asked($requests), ['GET /v2/plugins/' . uc($GUID) . '/state'], 'asked for by its ID');
};

subtest 'v2: options are sent in the types the server has them in' => sub {
  my ($dns, $requests) = Local::Canned->client([$OPTIONS, $DONE], server_version => '9.1');
  my @changes = (
    General_TrayBar       => 0,
    Log_ActiveLog_Lines   => '250',
    General_Name          => 7,
    DNS_Recursion_Allow   => { Match => 'List', IPs => ['192.0.2.1'] },
    DNS_RespFilter_Remove => [],
  );
  is($dns->set_options(@changes), undef, 'several options are changed at once');
  is_deeply(
    asked($requests),
    ['GET /v2/options', 'PATCH /v2/options'],
    'with one request after a look'
  );
  is(
    $requests->[1]->content,
    '{"DNS_Recursion_Allow":{"IPs":["192.0.2.1"],"Match":"List"},"DNS_RespFilter_Remove":[],'
      . '"General_Name":"7","General_TrayBar":false,"Log_ActiveLog_Lines":250}',
    'each as the server has it: true or false, a number, a text, an object, a list'
  );

  ($dns, $requests) = Local::Canned->client([$OPTIONS], server_version => '9.1');
  is_refused(
    sub { $dns->set_options(Log_ActiveLog_Lines => 'many', General_Name => 'ns2') },
    'Log_ActiveLog_Lines',
    q{'Log_ActiveLog_Lines' is a number on the server, and not 'many'},
    'a value of another kind than the one the server has'
  );
  is_refused(
    sub { $dns->set_options(General_Name => 'ns2', general_name => 'ns3') },
    'general_name',
    q{The server has no option 'general_name'},
    'a name in other letters than the server writes it in'
  );
  is_refused(
    sub { $dns->set_options(General_Name => undef) },
    'General_Name',
    q{'General_Name' needs a value},
    'an option with no value'
  );
  is_deeply(
    asked($requests),
    [('GET /v2/options') x 3],
    'none of which is sent, not even the good part'
  );
};

subtest 'v2: an option that cuts the connection' => sub {
  my $cut = 'Server closed connection without sending any data back';
  my ($dns, $requests) = Local::Canned->client([$OPTIONS, $cut], server_version => '9.1');
  is($dns->set_options(HTTPAPI_Auth => 2),
    undef, 'no answer to a change of how the API is reached is no error');
  is_deeply(sent($requests->[1]), { HTTPAPI_Auth => 2 }, 'the change was sent');

  ($dns, $requests) = Local::Canned->client([$OPTIONS, $cut], server_version => '9.1');
  is($dns->set_options(General_Name => 'ns2', HTTPAPI_Password => 'new'),
    undef, 'nor is it with other options changed at once');

  ($dns) = Local::Canned->client([$OPTIONS, $cut], server_version => '9.1');
  my $error = error_of(sub { $dns->set_options(General_Name => 'ns2') });
  isa_ok($error, 'SimpleDNSPlus::Error::Transport', 'no answer to a change of anything else');
  ($dns) = Local::Canned->client([$OPTIONS, $cut], server_version => '9.1');
  isa_ok(
    error_of(sub { $dns->set_options(HTTP_Proxy => 'proxy.example.net') }),
    'SimpleDNSPlus::Error::Transport',
    'also of an option with a name that only begins alike'
  );

  ($dns) =
    Local::Canned->client([$OPTIONS, [400, 'Error parsing JSON or data']], server_version => '9.1');
  $error = error_of(sub { $dns->set_options(HTTPAPI_Auth => 2) });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'a refusal of a change of how the API is reached');
  is($error->status, 400, 'is the error it is');

  ($dns) = Local::Canned->client([$cut], server_version => '9.1');
  isa_ok(
    error_of(sub { $dns->set_options(HTTPAPI_Auth => 2) }),
    'SimpleDNSPlus::Error::Transport',
    'no answer to the look at the options'
  );

  # Where the server has nothing to go by, a value goes as it is given, whatever it is.
  my $nothing_yet = [200, '{"HTTPAPI_Later":null}'];
  ($dns, $requests) = Local::Canned->client([$nothing_yet, $cut], server_version => '9.1');
  $error = error_of(sub { $dns->set_options(HTTPAPI_Later => bless {}, 'Local::Thing') });
  ok(defined $error && !ref $error, 'a change that cannot be written as JSON fails as Perl says');
  is(scalar @{$requests}, 1, 'and is not taken for the cut, since nothing was sent');

  ($dns, $requests) = Local::Canned->client([$OPTIONS, $DONE], server_version => '9.1');
  is($dns->set_options(HTTPAPI_Auth => '2'), undef,                'and an answer is fine too');
  is($requests->[1]->content,                '{"HTTPAPI_Auth":2}', 'to the same request');
};

subtest 'v2: settings that are replaced as a whole' => sub {
  my ($dns, $requests) = Local::Canned->client([$BLOCKING, $DONE], server_version => '9.1');
  $dns->set_ip_block(AutoBlock => { Enabled => 1 }, Trusted => ['192.0.2.1']);
  is_deeply(
    asked($requests),
    ['GET /v2/ipblock', 'PUT /v2/ipblock'],
    'the IP blocking is read and sent'
  );
  is(
    $requests->[1]->content,
    '{"AutoBlock":{"Enabled":true,"MaxReqs":250,"Mode":"RateLimit"},"Blocked":["192.0.2.9"],'
      . '"Later":{"Added":true},"Trusted":["192.0.2.1"]}',
    'whole: the changes in their types, and the rest as it came, whatever a later server adds'
  );

  ($dns, $requests) = Local::Canned->client([$PLUGINS, $DONE], server_version => '9.1');
  $dns->set_plugins(Instances =>
      [{ ID => 'a', Enabled => 0, Config => { Port => '9' } }, { ID => 'b', Enabled => 1 }]);
  is_deeply(
    asked($requests),
    ['GET /v2/plugins', 'PUT /v2/plugins'],
    'the plug-ins are read and sent'
  );
  is(
    $requests->[1]->content,
    '{"Instances":[{"Config":{"Port":9},"Enabled":false,"ID":"a"},{"Enabled":true,"ID":"b"}],'
      . '"LocalZones":0}',
    'with each instance written like the one the server has'
  );

  ($dns, $requests) = Local::Canned->client([$BLOCKING], server_version => '9.1');
  is_refused(
    sub { $dns->set_ip_block(Allowed => []) },
    'Allowed',
    q{The server has no IP blocking setting 'Allowed'},
    'a part the IP blocking does not have'
  );
  is_refused(
    sub { $dns->set_ip_block(AutoBlock => { MaxReqs => 'few' }) },
    'AutoBlock',
    q{'AutoBlock.MaxReqs' is a number on the server, and not 'few'},
    'a value of another kind'
  );
  is_refused(
    sub { $dns->set_ip_block(Blocked => '192.0.2.1') },
    'Blocked',
    q{'Blocked' is a list on the server, and not '192.0.2.1'},
    'one address where a list goes'
  );
  is_deeply(asked($requests), [('GET /v2/ipblock') x 3], 'none of which is sent');

  ($dns) = Local::Canned->client([$PLUGINS], server_version => '9.1');
  is_refused(
    sub { $dns->set_plugins(Plugins => []) },
    'Plugins',
    q{The server has no plug-in setting 'Plugins'},
    'a part the plug-ins do not have'
  );

  ($dns) = Local::Canned->client([$BLOCKING, [400, 'Error parsing JSON or data']],
    server_version => '9.1');
  my $error = error_of(sub { $dns->set_ip_block(Blocked => ['not an address']) });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'what the server refuses');
  is($error->status, 400, 'is passed on');
};

subtest 'the cache' => sub {
  my ($dns, $requests) =
    Local::Canned->client([[200, 'OK - Cache cleared']], server_version => '5.3');
  is($dns->clear_cache, undef, 'v1: cleared');
  is_deeply(asked($requests), ['POST /clearcache'], 'with a POST');
  is($requests->[0]->header('Content-Length'), 0, 'that says its length, which is none');

  ($dns, $requests) = Local::Canned->client([$DONE], server_version => '9.1');
  is($dns->clear_cache, undef, 'v2: cleared');
  is_deeply(asked($requests), ['DELETE /v2/cache'], 'with a DELETE');

  for my $version ('5.3', '9.1') {
    my ($failing) = Local::Canned->client([[500, 'Out of order']], server_version => $version);
    isa_ok(error_of(sub { $failing->clear_cache }),
      'SimpleDNSPlus::Error::HTTP', "$version: a failure");
  }
};

is_deeply(\@warnings, [], 'nothing warned');

done_testing;
