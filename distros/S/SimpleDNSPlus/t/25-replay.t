use 5.014;
use warnings;

use lib 't/lib';

use JSON::PP ();
use Local::Replay;
use Test::More;

# The other tests answer the module from the recordings through Local::Replay. This one checks
# that helper, and with it something about the module: that the transport can send every
# request the capture tool sent, and gets back what the server answered.

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

sub groups_of {
  my (@exchanges) = @_;
  my %seen;
  $seen{ $_->{group} } = 1 for @exchanges;
  my @groups = sort keys %seen;
  return @groups;
}

# The arguments that make the client send a recorded request again.
sub request_arguments {
  my ($exchange) = @_;
  my $request    = $exchange->{request};
  my $type       = $request->{type} // q{};
  my @body =
    $type eq 'application/x-www-form-urlencoded'
    ? (form => [Local::Replay::pairs($request->{body})])
    : $type eq 'application/json' ? (json => JSON::PP->new->allow_nonref->decode($request->{body}))
    : length $type                ? (text => $request->{body})
    :                               ();
  return ($request->{method}, $request->{target}, @body, any_status => 1);
}

subtest 'what is recorded' => sub {
  is_deeply(
    [Local::Replay->servers],
    [qw(5.0 5.1 5.2 5.3 6.0 8.0 8.0-v1-off 9.1 9.1-v1-on)],
    'the servers'
  );

  my $replay = Local::Replay->new(server => '8.0');
  is($replay->server, '8.0',                         'server');
  is($replay->url,    'http://dns.example.net:8053', 'url');
  cmp_ok(scalar($replay->exchanges), '>', 500, 'the exchanges of a server');
  my ($first) = $replay->exchanges;
  is_deeply([sort keys %{$first}], [qw(group key label request response)],
    'what an exchange holds');
  is($first->{group}, 'detect', 'the first group comes first');

  my $one_group = Local::Replay->new(server => '8.0', group => 'v2-records');
  is_deeply([groups_of($one_group->exchanges)], ['v2-records'], 'one group by name');
  my $some_groups = Local::Replay->new(server => '8.0', group => qr/\Aboth-/);
  my @both        = groups_of($some_groups->exchanges);
  is(scalar(@both),                    5, 'several groups by pattern');
  is(scalar(grep { /\Aboth-/ } @both), 5, 'and only those');

  like(error_of(sub { Local::Replay->new }), qr/\AWhich server to replay[?]/, 'a server is needed');
  like(
    error_of(sub { Local::Replay->new(server => '7.0') }),
    qr/\ANothing is recorded for a server '7[.]0'/,
    'an unknown server'
  );
  like(
    error_of(sub { Local::Replay->new(server => '8.0', group => 'v3-zones') }),
    qr/\ANo recording group of '8[.]0' matches 'v3-zones'/,
    'an unknown group'
  );
};

subtest 'a client is answered from the recording' => sub {
  my $replay = Local::Replay->new(server => '8.0');
  my $dns    = $replay->client;
  isa_ok($dns, 'SimpleDNSPlus');

  my $response = $dns->request(GET => '/v2/zones/nonexistent.test', any_status => 1);
  is($response->status,           404,                                               'status');
  is($response->text,             'Zone not found',                                  'body');
  is($response->header('Server'), 'Simple-DNS-Plus/8.0.110.0 Microsoft-HTTPAPI/2.0', 'header');
  is(scalar($replay->requests),         1,                            'the request is kept');
  is(($replay->requests)[0]->uri->path, '/v2/zones/nonexistent.test', 'as LWP sent it');

  is($replay->client(timeout => 5)->user_agent->timeout, 5, 'arguments reach the client');
};

subtest 'the same request, spelled another way' => sub {
  my $replay = Local::Replay->new(server => '6.0', group => 'v1-zone-lists');
  my ($xml) = grep { $_->{request}{target} =~ /listtype=xml/ && $_->{request}{target} =~ /&/ }
    $replay->exchanges;
  ok($xml, 'a recorded request with two parameters: ' . ($xml ? $xml->{request}{target} : 'none'))
    or return;

  my ($path, $query) = split /[?]/, $xml->{request}{target};
  my @pairs    = Local::Replay::pairs($query);
  my @reversed = map { @pairs[2 * $_, 2 * $_ + 1] } reverse 0 .. $#pairs / 2;
  my $dns      = $replay->client;
  for my $spelling (\@pairs, \@reversed, {@pairs}) {
    $replay->position(0);
    is($dns->request(GET => $path, query => $spelling)->bytes,
      $replay->body_bytes($xml), 'answered');
  }

  my $records = Local::Replay->new(server => '8.0', group => 'v2-records');
  my ($patch) = grep { $_->{request}{method} eq 'PATCH' } $records->exchanges;
  my $spaced  = JSON::PP->new->pretty->encode(JSON::PP->new->decode($patch->{request}{body}));
  isnt($spaced, $patch->{request}{body}, 'JSON laid out differently');
  my ($method, $target, undef, $data) = request_arguments($patch);
  is(
    $records->client->request($method, $target, json => $data, any_status => 1)->status,
    $patch->{response}{status},
    'is the same request'
  );
};

subtest 'the recording is walked forwards' => sub {
  my $replay = Local::Replay->new(server => '8.0', group => 'v2-records');
  my $dns    = $replay->client;
  my @files  = grep {
    $_->{request}{method} eq 'GET' && $_->{request}{target} eq '/v2/zones/capture.test/masterfile'
  } $replay->exchanges;
  cmp_ok(scalar @files, '>=', 3, 'the zone file was read several times while the zone changed');
  isnt($replay->body_bytes($files[0]), $replay->body_bytes($files[1]), 'with different answers');

  my $read = sub { $dns->request(GET => '/v2/zones/capture.test/masterfile')->bytes };
  is($replay->position, 0,                              'it starts at the first exchange');
  is($read->(),         $replay->body_bytes($files[0]), 'the first read gets the first answer');
  is($read->(),         $replay->body_bytes($files[1]), 'the second read gets the second');

  $replay->skip_to($files[-1]{label});
  is($read->(), $replay->body_bytes($files[-1]), 'skip_to starts at a label');
  is($read->(), $replay->body_bytes($files[-1]), 'after the last one, it answers again');

  $replay->position(0);
  is($read->(), $replay->body_bytes($files[0]), 'position starts at a number');
  like(
    error_of(sub { $replay->skip_to('no such label') }),
    qr/\ANo recorded exchange of '8[.]0' is labelled 'no such/,
    'an unknown label'
  );
};

subtest 'a request that was never recorded' => sub {
  my $replay = Local::Replay->new(server => '5.0');
  my $error =
    error_of(sub { $replay->client->request(GET => '/v2/zones', query => { type => 'primary' }) });
  isa_ok($error, 'SimpleDNSPlus::Error::Transport');
  my $missing = 'nothing is recorded on 5.0 for GET /v2/zones?type=primary';
  is(
    $error->message,
    "No answer to GET http://dns.example.net:8053/v2/zones?type=primary: $missing",
    'says what is missing'
  );
  is_deeply([$replay->unanswered], ['GET /v2/zones?type=primary'], 'and is listed');
};

subtest 'requests recorded without the right password' => sub {
  for my $server (qw(5.0 6.0 9.1)) {
    my $replay  = Local::Replay->new(server => $server);
    my ($probe) = grep { ($_->{request}{auth} // q{}) eq 'none' } $replay->exchanges;
    my $path    = $probe->{request}{target};

    my $none = error_of(sub { $replay->client(credentials => 'none')->request(GET => $path) });
    is($none->status, 401, "$server: no password is a 401");
    like($none->message, qr/asks for a user name and password\z/, "$server: and says so");

    my $bad = error_of(sub { $replay->client(credentials => 'bad')->request(GET => $path) });
    is($bad->status, 401, "$server: a wrong password is a 401");
    like($bad->message, qr/refused the user name and password\z/, "$server: and says so");

    is($replay->client->request(GET => $path)->status, 200, "$server: the right one gets in");
  }
  like(
    error_of(sub { Local::Replay->new(server => '5.0')->client(credentials => 'expired') }),
    qr/\AThe recording has no requests made with 'expired'/,
    'an unknown kind'
  );
};

subtest 'an answer with text outside ASCII' => sub {
  my $replay   = Local::Replay->new(server => '9.1', group => 'v2-zone-lists');
  my $response = $replay->client->request(GET => '/v2/zones');
  like($response->bytes, qr/\xC3\xA9/, 'is in UTF-8, as the server sent it');
  like($response->text,  qr/\x{E9}/,   'and reads as the same characters');
  unlike($response->text, qr/\x{C3}/, 'decoded once');
};

subtest 'what the recorder can write and no recording has yet' => sub {
  my $replay = Local::Replay->new(server => '8.0', group => 'v1-zone-lists');
  is($replay->body_bytes({ response => { body_base64 => 'AP8=' } }),
    "\x00\xFF", 'a body that is not text');
  is($replay->body_bytes({ response => { body_omitted => 5000 } }), q{},
    'a body that was left out');

  my ($failed) = grep { !$_->{request}{auth} && $_->{request}{method} eq 'GET' } $replay->exchanges;
  local $failed->{response} = { client_error => 'the connection was closed' };
  my $error = error_of(sub { $replay->client->request(GET => $failed->{request}{target}) });
  isa_ok($error, 'SimpleDNSPlus::Error::Transport', 'a request the server did not answer');
  like($error->message, qr/: the connection was closed\z/, 'fails again, for the same reason');
  is_deeply([$replay->unanswered], [], 'and is not taken for a missing one');
};

subtest 'the pairs of a query or a form' => sub {
  my @pairs = Local::Replay::pairs('a=1&b&c=x+y%20z&d=%C3%B1&e=1=2');
  is_deeply(
    \@pairs,
    ['a', 1, 'b', q{}, 'c', 'x y z', 'd', "\x{F1}", 'e', '1=2'],
    'decoded, in order'
  );
  is_deeply([Local::Replay::pairs(undef)], [], 'none');
};

# Every recorded request is sent again through the client: the transport can send all of
# them, and each gets the status and the bytes that were recorded for it.
for my $server (Local::Replay->servers) {
  subtest "every exchange of $server" => sub {
    my $replay  = Local::Replay->new(server => $server);
    my %clients = map { $_ => $replay->client(credentials => $_) } qw(ok none bad);
    my @wrong;
    my $index = 0;
    for my $exchange ($replay->exchanges) {
      $replay->position($index++);
      my $dns      = $clients{ $exchange->{request}{auth} // 'ok' };
      my $response = eval { $dns->request(request_arguments($exchange)) };
      my $problem =
         !$response ? "no answer: $@"
        : $response->status != $exchange->{response}{status}
        ? 'another status: ' . $response->status
        : $response->bytes ne $replay->body_bytes($exchange) ? 'another body'
        :                                                      next;
      push @wrong, "$exchange->{group} / $exchange->{label}: $problem";
    }
    is_deeply(\@wrong,               [], "each of the $index got what was recorded");
    is_deeply([$replay->unanswered], [], 'none was missing from the recording');
  };
}

done_testing;
