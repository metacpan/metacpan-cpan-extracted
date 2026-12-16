use 5.014;
use warnings;

use lib 't/lib';

use HTTP::Response;
use Local::Canned;
use Local::Replay;
use Test::More;

use SimpleDNSPlus::Server;
use SimpleDNSPlus::Transport;

# How the module finds out which server it is talking to: against what each version really
# answered, and against the answers no recording has.

my %RECORDED = (
  '5.0' => ['5.0.125.0', 'v1'],
  '5.1' => ['5.1.138.0', 'v1'],
  '5.2' => ['5.2.129.0', 'v1'],
  '5.3' => ['5.3.104.0', 'v1'],
  '6.0' => ['6.0.120.0', 'v1'],
  '8.0' => ['8.0.110.0', 'v2'],
  '9.1' => ['9.1.117',   'v2'],
);
my $SDNS_8 = 'Simple-DNS-Plus/8.0.110.0 Microsoft-HTTPAPI/2.0';
my $NGINX  = 'nginx/1.27.0';
my $URL    = 'http://dns.example.net:8053';

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

sub sent {
  my ($requests) = @_;
  return [map { $_->method . q{ } . $_->uri->path_query } @{$requests}];
}

sub warnings_of {
  my ($code) = @_;
  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, @_ };
  $code->();
  return @warnings;
}

sub server_stating {
  my (%stated) = @_;
  my $transport = SimpleDNSPlus::Transport->new(url => $URL);
  return SimpleDNSPlus::Server->new(transport => $transport, %stated);
}

# A server behind a proxy, which answers the two questions with these: [$status, $body] each.
sub server_answering {
  my (@answers) = @_;
  my $transport = SimpleDNSPlus::Transport->new(url => $URL);
  $transport->user_agent->add_handler(
    request_send => sub {
      my ($status, $body) = @{ shift @answers };
      return HTTP::Response->new($status, 'Whatever', [Server => $NGINX], $body);
    }
  );
  return SimpleDNSPlus::Server->new(transport => $transport);
}

subtest 'every recorded server says what it is in one request' => sub {
  for my $name (sort keys %RECORDED) {
    my ($version, $api) = @{ $RECORDED{$name} };
    my $replay = Local::Replay->new(server => $name);
    my $dns    = $replay->client;
    is(scalar($replay->requests), 0,        "$name: nothing is asked before it is needed");
    is($dns->server_version,      $version, "$name: version $version");
    is($dns->api,                 $api,     "$name: API $api");
    is($dns->server_version,      $version, "$name: and again");
    is_deeply(sent([$replay->requests]), ['GET /v2/statistics'], "$name: one request in all");
  }
};

subtest 'the API is asked for first' => sub {
  my $replay = Local::Replay->new(server => '6.0');
  my $dns    = $replay->client;
  is($dns->api,                 'v1',        'the API');
  is($dns->server_version,      '6.0.120.0', 'then the version');
  is(scalar($replay->requests), 1,           'still one request');
};

subtest 'a version that was stated is not asked for' => sub {
  my %api_of = (
    '5.0'       => 'v1',
    '6.0.120.0' => 'v1',
    '7.9'       => 'v1',
    '8.0'       => 'v2',
    '9.1.117'   => 'v2',
    '10.0'      => 'v2'
  );
  for my $version (sort keys %api_of) {
    my ($dns, $requests) = Local::Canned->client(['nobody is there'], server_version => $version);
    is($dns->server_version, $version,          "$version: is the version");
    is($dns->api,            $api_of{$version}, "$version: means API $api_of{$version}");
    is_deeply(sent($requests), [], "$version: nothing was asked");
  }

  my ($dns, $requests) =
    Local::Canned->client(['nobody is there'], server_version => '8.0', api => 'v1');
  is($dns->api, 'v1', 'the API can be stated too, against what the version means');
  is_deeply(sent($requests), [], 'and nothing is asked');
};

subtest 'an API that was stated is not asked for, and the version still is' => sub {
  my $replay = Local::Replay->new(server => '8.0');
  my $dns    = $replay->client(api => 'v1');
  is($dns->api, 'v1', 'the API is the stated one, on a server that has both');
  is_deeply(sent([$replay->requests]), [], 'nothing was asked for it');
  is($dns->server_version, '8.0.110.0', 'the version is the server\'s');
  is_deeply(sent([$replay->requests]), ['GET /v2/statistics'], 'which takes the one request');
};

subtest 'what cannot be stated' => sub {
  for my $bad ('v3', 'V2', '2', q{}) {
    my $error = error_of(sub { server_stating(api => $bad) });
    isa_ok($error, 'SimpleDNSPlus::Error::Invalid', "api '$bad'");
    is($error->argument, 'api',                                'names the argument');
    is($error->message,  "'api' must be 'v1' or 'v2': '$bad'", 'and says what it can be');
  }
  for my $bad ('eight', '8', '8.', '8.0-beta', 'v8.0', q{}) {
    my $error = error_of(sub { server_stating(version => $bad) });
    isa_ok($error, 'SimpleDNSPlus::Error::Invalid', "version '$bad'");
    is($error->argument, 'server_version', 'names the argument as SimpleDNSPlus has it');
    is($error->message,  "'server_version' must be a version such as 8.0: '$bad'", 'and says so');
  }
  my $error = error_of(sub { SimpleDNSPlus->new(url => 'http://dns.example.net', api => 'v3') });
  is($error->argument, 'api', 'SimpleDNSPlus->new refuses them too');
};

subtest 'versions are compared number by number' => sub {
  my @cases = (
    ['8.0.110.0', '8.0',       1],
    ['8.0.110.0', '8.0.110.0', 1],
    ['8.0.110.0', '8.0.111',   0],
    ['8.0.110.0', '8.1',       0],
    ['8.0.110.0', '5.2',       1],
    ['9.1.117',   '9.1.117.0', 1],
    ['9.1.117',   '9.1.117.1', 0],
    ['5.2.129.0', '5.10',      0],
    ['5.10',      '5.2',       1],
    ['10.0',      '9.1',       1],
    ['6.0',       '6.0.120',   0],
    ['6.0',       '6',         1],
  );
  for my $case (@cases) {
    my ($version, $wanted, $expected) = @{$case};
    my $is = server_stating(version => $version)->at_least($wanted) ? 1 : 0;
    is($is, $expected, "$version is " . ($expected ? q{} : 'not ') . "at least $wanted");
  }
};

subtest 'behind a proxy that replaces the Server header, the configuration says the version' =>
  sub {
  my %behind = map { $_ => $RECORDED{$_} } qw(5.1 5.2 5.3 6.0 8.0);
  for my $name (sort keys %behind) {
    my ($version, $api) = @{ $behind{$name} };
    my $replay = Local::Replay->new(server => $name, group => 'detect', behind => $NGINX);
    my $dns    = $replay->client;
    is($dns->api, $api, "$name: API $api, from the status of the first answer");
    is_deeply(sent([$replay->requests]), ['GET /v2/statistics'], "$name: which is all it takes");
    is($dns->server_version, $version, "$name: version $version");
    is($dns->server_version, $version, "$name: and again");
    is_deeply(
      sent([$replay->requests]),
      ['GET /v2/statistics', 'GET /getconfig'],
      "$name: with one more request, made once"
    );
    is_deeply([warnings_of(sub { $dns->supports('zone_groups') })], [], "$name: and no warning");
    ok($dns->supports('zone_groups'), "$name: it has zone groups");
  }
  };

subtest 'a server that says its version nowhere, and has the API v. 2' => sub {
  my $replay = Local::Replay->new(server => '9.1', group => 'detect', behind => $NGINX);
  my $dns    = $replay->client;
  is($dns->api,            'v2',  'the API is known');
  is($dns->server_version, undef, 'the version is not');
  is($dns->server_version, undef, 'nor the second time');
  is_deeply(
    sent([$replay->requests]),
    ['GET /v2/statistics', 'GET /getconfig'],
    'after asking for both, once'
  );
  ok($dns->supports('zone_groups'), 'what every server with that API has is there');

  my $old_api =
    Local::Replay->new(server => '9.1', group => 'detect', behind => $NGINX)->client(api => 'v1');
  my @warnings = warnings_of(sub { ok($old_api->supports('zone_groups'), 'through v. 1 too') });
  is_deeply(\@warnings, [], 'without a warning: a server with the API v. 2 is 8.0 at least');

  my $server = server_answering([200, '{}'], [404, 'URL path does Not exist']);
  ok($server->at_least('8.0'), 'it is at least 8.0');
  ok($server->at_least('5.2'), 'and at least anything before');
  my $error = error_of(sub { $server->at_least('8.0.1') });
  isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', 'whether it is anything later');
  is(
    $error->message,
    'The answers from http://dns.example.net:8053 do not say which version of Simple DNS Plus'
      . q{ it is, as they do unless something in between removes the 'Server' header: say it}
      . q{ with 'server_version'},
    'is not known, and the error says what to do'
  );
};

subtest 'a server that says its version nowhere, and has neither API v. 2 nor getconfig' => sub {
  my $replay = Local::Replay->new(server => '5.0', group => 'detect', behind => $NGINX);
  my $dns    = $replay->client;
  is($dns->api,            'v1',  'the API is known');
  is($dns->server_version, undef, 'the version is not');
  is_deeply([warnings_of(sub { ok($dns->supports('zones'), 'zones are there') })],
    [], 'what every server has needs no guess, and gives no warning');

  my $supported;
  my $line     = __LINE__ + 1;
  my @warnings = warnings_of(sub { $supported = $dns->supports('zone_groups') });
  is($supported, 0, 'it is taken for 5.0, which has no zone groups');

  # Carp ends its messages with a period from 1.25 on, and Perl 5.14 comes with 1.20.
  my ($said, $where) = ($warnings[0] // q{}) =~ /\A(.*) at (.*?)[.]?\n\z/ms;
  is(
    $said,
    q{http://dns.example.net:8053 does not say which version of Simple DNS Plus it is, in the}
      . q{ 'Server' header of its answers or with 'getconfig': it is taken for 5.0, the one that}
      . q{ answers like that. Say which it is with 'server_version'},
    'with a warning that says what to do'
  );
  is($where,           __FILE__ . " line $line", 'about the line that asked');
  is(scalar @warnings, 1,                        'one warning');

  my $error;
  @warnings = warnings_of(
    sub {
      $error = error_of(sub { $dns->zone_groups });
    }
  );
  isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', 'asking for the zone groups');
  is($error->message, q{'zone_groups' is not available on Simple DNS Plus}, 'with its message');
  is_deeply(\@warnings, [], 'and the warning is not repeated');
  is(scalar($replay->requests), 2, 'two requests in all');

  my $server = server_answering([404, 'Not Found'], [404, 'Not Found']);
  is_deeply([warnings_of(sub { ok($server->at_least('5.0'), 'it is at least 5.0') })],
    [], 'which is no guess');
  is(scalar(warnings_of(sub { ok(!$server->at_least('5.0.1'), 'and nothing later') })),
    1, 'which is one');

  my $told = Local::Replay->new(server => '5.0', group => 'detect', behind => $NGINX)
    ->client(server_version => '5.2');
  is_deeply([warnings_of(sub { ok($told->supports('zone_groups'), 'with the version stated') })],
    [], 'there is nothing to warn of');
};

subtest 'a configuration that does not say the version' => sub {
  my @not_saying = (
    '<!DOCTYPE html><html><body>Welcome to nginx!</body></html>',
    '<?xml version="1.0"?><config><General ServerName="x" /></config>',
    '<?xml version="1.0"?><config Version="eight"></config>',
    '<?xml version="1.0"?><settings><config2 Version="8.0.110.0" /></settings>',
    '<?xml version="1.0"?><configuration Version="8.0.110.0" />',
    '<?xml version="1.0"?><config GUIPort="53053"><Plugin Version="2.0.1" /></config>',
    q{},
  );
  for my $body (@not_saying) {
    my $server = server_answering([404, 'Not Found'], [200, $body]);
    is($server->version, undef, 'the version is not known: ' . substr $body, 0, 40);
    ok($server->at_least('5.0'), 'it is at least 5.0');
    my $error;
    my @warnings = warnings_of(
      sub {
        $error = error_of(sub { $server->at_least('5.2') });
      }
    );
    isa_ok($error, 'SimpleDNSPlus::Error::Unsupported', 'whether it is anything later');
    like($error->message, qr/say it with 'server_version'\z/, 'is an error that says what to do');
    is_deeply(\@warnings, [], 'and not a guess: something did answer where 5.0 has nothing');
  }

  my @saying = (
    ['<config Version="6.0.120.0">',                                              '6.0.120.0'],
    [qq{\x{EF}\x{BB}\x{BF}<?xml version="1.0"?>\r\n<config\n Version="9.0.5" />}, '9.0.5'],
    ['<?xml version="1.0"?><config GUIPort="53053" Version="5.2.129.0" />',       '5.2.129.0'],
  );
  for my $case (@saying) {
    my ($body, $version) = @{$case};
    is(server_answering([404, 'Not Found'], [200, $body])->version, $version, "it is $version");
  }
};

subtest 'a server that does not answer the second question properly' => sub {
  for my $status (301, 403, 500, 503) {
    my ($dns) = Local::Canned->client([[404, 'Not Found', Server => $NGINX], [$status, 'no']]);
    is($dns->api, 'v1', "status $status: the API is known from the first answer");
    my $error = error_of(sub { $dns->server_version });
    isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'asking for the version');
    like($error->message, qr{\AGET /getconfig failed with status $status}, 'with the message');
  }

  my ($dns, $requests) = Local::Canned->client(
    [[404, 'Not Found', Server => $NGINX], 'Connection reset', [200, '<config Version="6.0.1">']]);
  isa_ok(error_of(sub { $dns->server_version }), 'SimpleDNSPlus::Error::Transport', 'a failure');
  is($dns->server_version, '6.0.1', 'is asked again the next time');
  is($dns->server_version, '6.0.1', 'and then remembered');
  is_deeply(
    sent($requests),
    ['GET /v2/statistics', 'GET /getconfig', 'GET /getconfig'],
    'without asking the first question again'
  );

  my $refusing = server_answering([404, 'Not Found'], [404, '<config Version="6.0.1">']);
  is($refusing->version, undef, 'what a refusal has in its body is not read');

  my ($none) = Local::Canned->client([[200, '{}'], [404, 'Not Found']]);
  is($none->server_version, undef, 'no Server header at all is the same as a replaced one');
};

subtest 'a server that does not answer the question properly' => sub {
  for my $status (301, 403, 500, 503) {
    my ($dns) = Local::Canned->client([[$status, 'no', Server => $SDNS_8]]);
    my $error = error_of(sub { $dns->server_version });
    isa_ok($error, 'SimpleDNSPlus::Error::HTTP', "status $status");
    is($error->status, $status, 'with that status');
    like(
      $error->message,
      qr{\AGET /v2/statistics failed with status $status},
      'and the usual message'
    );
  }

  my ($locked) =
    Local::Canned->client([[401, q{}, 'WWW-Authenticate' => 'Basic realm="Simple DNS Plus"']]);
  like(
    error_of(sub { $locked->api })->message,
    qr/asks for a user name and password\z/,
    'a 401 is an error too'
  );

  my ($dns, $requests) =
    Local::Canned->client(['Connection refused', [200, '{}', Server => $SDNS_8]]);
  isa_ok(
    error_of(sub { $dns->server_version }),
    'SimpleDNSPlus::Error::Transport',
    'a server that is down'
  );
  is($dns->server_version, '8.0.110.0', 'is asked again the next time');
  is($dns->api,            'v2',        'and then remembered');
  is(scalar @{$requests},  2,           'two requests: the failed one and the good one');
};

done_testing;
