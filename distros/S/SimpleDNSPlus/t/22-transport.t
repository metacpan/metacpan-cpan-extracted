use 5.014;
use warnings;
use utf8;

use Digest::MD5 qw(md5_hex);
use Encode      qw(encode);
use HTTP::Response;
use HTTP::Status qw(status_message);
use MIME::Base64 qw(encode_base64);
use Test::More;

use SimpleDNSPlus::Transport;

my $URL = 'http://dns.example.net:8053';

# What went out, in order. No test touches the network: a handler answers in its place, at
# the point where LWP would open a connection, so that everything LWP does around a request
# (authentication above all) is the real thing.
my @wire;

sub answer {
  my ($status, $body, @headers) = @_;
  return HTTP::Response->new($status, status_message($status), \@headers, $body // q{});
}

sub transport {
  my ($answering, %arguments) = @_;
  my $transport = SimpleDNSPlus::Transport->new(url => $URL, %arguments);
  $transport->user_agent->add_handler(
    request_send => sub {
      my ($request) = @_;
      push @wire, $request;
      return $answering->($request);
    }
  );
  @wire = ();
  return $transport;
}

sub accepting {
  return transport(sub { answer(200, 'OK') }, @_);
}

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

sub refused {
  my ($code, $argument, $pattern, $name) = @_;
  my $error = error_of($code);
  return subtest $name => sub {
    isa_ok($error, 'SimpleDNSPlus::Error::Invalid') or return;
    is($error->argument, $argument, 'argument');
    like($error->message, $pattern, 'message');
  };
}

subtest 'new: the address' => sub {
  my %expected = (
    'http://dns.example.net:8053'     => 'http://dns.example.net:8053',
    'http://dns.example.net:8053/'    => 'http://dns.example.net:8053',
    'http://DNS.Example.NET:8053///'  => 'http://dns.example.net:8053',
    '  http://dns.example.net:8053 '  => 'http://dns.example.net:8053',
    'https://www.example.net/dnsapi/' => 'https://www.example.net/dnsapi',
    'http://192.0.2.36:80'            => 'http://192.0.2.36',
  );
  for my $given (sort keys %expected) {
    is(SimpleDNSPlus::Transport->new(url => $given)->url, $expected{$given}, "'$given'");
  }

  refused(sub { SimpleDNSPlus::Transport->new }, 'url', qr/\A'url' is required/, 'none');
  for my $bad (
    'dns.example.net:8053',     'ftp://dns.example.net',
    'http://',                  'http:///zonelist',
    'mailto:admin@example.net', 'http://dns.example.net:8053/?zone=x',
    'http://dns.example.net/#top'
    )
  {
    refused(
      sub { SimpleDNSPlus::Transport->new(url => $bad) }, 'url',
      qr/\A'url' must be an http or https address/,       "'$bad'"
    );
  }
  refused(
    sub { SimpleDNSPlus::Transport->new(url => 'http://admin:secret@dns.example.net:8053') },
    'url',
    qr/must not hold a user name/,
    'a user name in the address'
  );
  unlike(
    error_of(sub { SimpleDNSPlus::Transport->new(url => 'http://admin:secret@dns.example.net') }),
    qr/secret/, 'the password is not repeated in the error');
};

subtest 'new: the other arguments' => sub {
  my $transport = SimpleDNSPlus::Transport->new(url => $URL);
  my $agent     = $transport->user_agent;
  isa_ok($agent, 'SimpleDNSPlus::UserAgent');
  is($agent->timeout, 60, 'timeout is 60 seconds when not given');
  like(
    $agent->agent,
    qr{\ASimpleDNSPlus/\Q$SimpleDNSPlus::Transport::VERSION\E libwww-perl/},
    'the agent names the module and its version'
  );
  is_deeply($agent->requests_redirectable, [], 'no method is redirected');

  is(SimpleDNSPlus::Transport->new(url => $URL, timeout => 5)->user_agent->timeout, 5, 'timeout');
  is(SimpleDNSPlus::Transport->new(url => $URL, timeout => 0.5)->user_agent->timeout,
    0.5, 'a fraction of a second');
  for my $bad (0, -1, 'soon', '1e3', q{}) {
    refused(
      sub { SimpleDNSPlus::Transport->new(url => $URL, timeout => $bad) },
      'timeout',
      qr/\A'timeout' must be a number of seconds/,
      "timeout '$bad'"
    );
  }

  refused(
    sub { SimpleDNSPlus::Transport->new(url => $URL, password => 'secret') },
    'password',
    qr/\A'password' needs 'username'/,
    'a password alone'
  );
  refused(
    sub { SimpleDNSPlus::Transport->new(url => $URL, user => 'admin') },
    'user',
    qr/\AUnknown argument 'user'\z/,
    'an unknown argument'
  );
  ok(SimpleDNSPlus::Transport->new(url => $URL, username => 'admin'), 'a user name alone is fine');
};

subtest 'the method' => sub {
  my $transport = accepting();
  for my $method (qw(GET HEAD POST PUT PATCH DELETE)) {
    $transport->request($method => '/zonelist');
    is($wire[-1]->method, $method, $method);
  }
  $transport->request(get => '/zonelist');
  is($wire[-1]->method, 'GET', 'lower case is accepted');

  @wire = ();
  refused(sub { $transport->request(OPTIONS => '/zonelist') },
    'method', qr/\AOPTIONS is never sent/, 'OPTIONS');
  refused(sub { $transport->request(options => '/zonelist') },
    'method', qr/\AOPTIONS is never sent/, 'options');
  my $allowed = 'DELETE, GET, HEAD, PATCH, POST, PUT';
  refused(
    sub { $transport->request(TRACE => '/zonelist') }, 'method',
    qr/\AThe method must be one of $allowed\z/,        'TRACE'
  );
  refused(
    sub { $transport->request(undef, '/zonelist') },
    'method', qr/\AThe method must be one of/,
    'no method'
  );
  is(scalar @wire, 0, 'nothing was sent for a refused method');
};

subtest 'the path' => sub {
  my $transport = accepting();
  my %expected  = (
    '/zonelist'                   => "$URL/zonelist",
    '/zonelist?listtype=xml'      => "$URL/zonelist?listtype=xml",
    '/v2/zones/example.com'       => "$URL/v2/zones/example.com",
    '/v2/zones/not%20a%20name%21' => "$URL/v2/zones/not%20a%20name%21",
    q{/}                          => "$URL/",
  );
  for my $path (sort keys %expected) {
    $transport->request(GET => $path);
    is($wire[-1]->uri, $expected{$path}, "'$path' is sent as it is");
  }

  $transport->request(GET => ['v2', 'zones', 'example.com', 'records']);
  is($wire[-1]->uri, "$URL/v2/zones/example.com/records", 'a list is joined');
  $transport->request(GET => ['v2', 'zones', 'not a zone name!']);
  is($wire[-1]->uri, "$URL/v2/zones/not%20a%20zone%20name%21", 'and each part is escaped');
  $transport->request(GET => ['v2', 'zones', 'a/b?c#d&e=f']);
  is($wire[-1]->uri, "$URL/v2/zones/a%2Fb%3Fc%23d%26e%3Df", 'a part cannot escape its place');
  $transport->request(GET => ['v2', 'zones', 'ñandú.example']);
  is($wire[-1]->uri, "$URL/v2/zones/%C3%B1and%C3%BA.example", 'text is sent as UTF-8');
  $transport->request(GET => ['v2', 'zones', 0]);
  is($wire[-1]->uri, "$URL/v2/zones/0", 'a part may be 0');

  my $under_path = transport(sub { answer(200) }, url => 'https://www.example.net/dnsapi/');
  $under_path->request(GET => '/zonelist');
  is(
    $wire[-1]->uri,
    'https://www.example.net/dnsapi/zonelist',
    'the path follows the one in the address'
  );

  @wire = ();
  refused(sub { $transport->request('GET') }, 'path', qr/\AThe path is required\z/, 'no path');
  for my $bad ('zonelist', 'v2/zones', q{}, '/zone list', "/zonelist\n", '/zonelist#top') {
    refused(
      sub { $transport->request(GET => $bad) },
      'path',
      qr/\AThe path must start with '\/'/,
      "'" . ($bad =~ s/\n/\\n/r) . q{'}
    );
  }
  refused(
    sub { $transport->request(GET => { zone => 'x' }) },
    'path', qr/\AThe path must start with/,
    'a hash'
  );
  refused(
    sub { $transport->request(DELETE => ['v2', 'zones', q{}]) },
    'path',
    qr/\AThe path has an empty part\z/,
    'an empty part'
  );
  refused(
    sub { $transport->request(DELETE => ['v2', 'zones', undef]) },
    'path',
    qr/\AThe path has an empty part\z/,
    'an undefined part'
  );
  refused(
    sub { $transport->request(GET => []) },
    'path',
    qr/\AThe path has an empty part\z/,
    'an empty list'
  );
  is(scalar @wire, 0, 'nothing was sent for a refused path');
};

subtest 'the query' => sub {
  my $transport = accepting();

  $transport->request(
    GET   => '/addrecord',
    query => { zone => 'example.com', name => 'www', data => '192.0.2.1' }
  );
  is(
    $wire[-1]->uri,
    "$URL/addrecord?data=192.0.2.1&name=www&zone=example.com",
    'a hash goes in the order of its names'
  );

  $transport->request(GET => '/addrecord', query => [zone => 'example.com', name => 'www']);
  is($wire[-1]->uri, "$URL/addrecord?zone=example.com&name=www", 'a list goes in its own order');

  $transport->request(GET => '/zonelist', query => [listtype => 'xml', listtype => 'simple']);
  is($wire[-1]->uri, "$URL/zonelist?listtype=xml&listtype=simple", 'a list may repeat a name');

  $transport->request(GET => '/x', query => ['a b&c' => 1, 'ñ' => 2]);
  is($wire[-1]->uri, "$URL/x?a%20b%26c=1&%C3%B1=2", 'a name is escaped too');

  $transport->request(
    GET   => '/addrecord',
    query => { data => 'v=spf1 a&b=c +all', comment => 'año 100%' }
  );
  is(
    $wire[-1]->uri,
    "$URL/addrecord?comment=a%C3%B1o%20100%25&data=v%3Dspf1%20a%26b%3Dc%20%2Ball",
    'names and values are escaped, as UTF-8'
  );

  $transport->request(
    GET   => '/addrecord',
    query => { zone => 'example.com', ttl => undef, comment => q{}, n => 0 }
  );
  is(
    $wire[-1]->uri,
    "$URL/addrecord?comment=&n=0&zone=example.com",
    'an undefined value is left out, an empty one and 0 are not'
  );

  $transport->request(GET => '/zonelist?listtype=xml', query => { zonegroup => 2 });
  is(
    $wire[-1]->uri,
    "$URL/zonelist?listtype=xml&zonegroup=2",
    'it adds to a query already in the path'
  );

  $transport->request(GET => '/zonelist', query => {});
  is($wire[-1]->uri, "$URL/zonelist", 'an empty one adds nothing');
  $transport->request(GET => '/zonelist', query => { zonegroup => undef });
  is($wire[-1]->uri, "$URL/zonelist", 'and neither does one with only undefined values');

  @wire = ();
  refused(
    sub { $transport->request(GET => '/zonelist', query => 'listtype=xml') }, 'query',
    qr/\A'query' must be a hash or a list of pairs\z/,                        'text'
  );
  refused(
    sub { $transport->request(GET => '/zonelist', query => ['listtype']) },
    'query', qr/\A'query' has a name without a value\z/,
    'an odd list'
  );
  refused(
    sub { $transport->request(GET => '/zonelist', query => { zone => ['a', 'b'] }) },
    'query',
    qr/\A'query' has a value that is not text: 'zone'\z/,
    'a value that is a list'
  );
  is(scalar @wire, 0, 'nothing was sent for a refused query');
};

subtest 'the body' => sub {
  my $transport = accepting();

  $transport->request(
    POST => '/updatezone',
    form => { zone => 'example.com', data => "\$TTL 3600\r\n@ IN A 192.0.2.1" }
  );
  is($wire[-1]->content_type, 'application/x-www-form-urlencoded', 'form: type');
  is($wire[-1]->content, 'data=%24TTL%203600%0D%0A%40%20IN%20A%20192.0.2.1&zone=example.com',
    'form: body');
  is($wire[-1]->uri, "$URL/updatezone", 'form: nothing added to the address');

  $transport->request(
    POST  => '/updatezone',
    query => { zone => 'example.com' },
    form  => [data => 'x']
  );
  is($wire[-1]->uri,     "$URL/updatezone?zone=example.com", 'query and form together: address');
  is($wire[-1]->content, 'data=x',                           'query and form together: body');

  $transport->request(POST => '/clearcache', form => {});
  is($wire[-1]->content,      q{}, 'an empty form is an empty body');
  is($wire[-1]->content_type, 'application/x-www-form-urlencoded', 'that is still a form');

  $transport->request(
    PUT  => '/v2/zones/example.com',
    json => { Type => 'Primary', Group => 2, Aliases => ['ñ'] }
  );
  is($wire[-1]->content_type, 'application/json', 'json: type');
  is(
    $wire[-1]->content,
    encode('UTF-8', '{"Aliases":["ñ"],"Group":2,"Type":"Primary"}'),
    'json: body, with sorted names and UTF-8'
  );
  $transport->request(PUT => '/v2/zonegroups', json => []);
  is($wire[-1]->content, '[]', 'json: an empty list');
  $transport->request(PUT => '/v2/zones/example.com', json => {});
  is($wire[-1]->content, '{}', 'json: an empty object');
  $transport->request(PUT => '/v2/x', json => 'text');
  is($wire[-1]->content, '"text"', 'json: a plain value');

  $transport->request(
    PUT  => '/v2/zones/example.com/masterfile',
    text => "\$TTL 3600\r\n; señal\r\n"
  );
  is($wire[-1]->header('Content-Type'), 'text/plain; charset=UTF-8',   'text: type');
  is($wire[-1]->content, encode('UTF-8', "\$TTL 3600\r\n; señal\r\n"), 'text: body, as UTF-8');

  @wire = ();
  for my $empty (q{}, "\r\n", "  \t ") {
    refused(
      sub { $transport->request(PUT => '/v2/zones/example.com/masterfile', text => $empty) },
      'text',
      qr/\A'text' must not be empty\z/,
      'empty text: ' . length($empty) . ' characters'
    );
  }
  refused(
    sub { $transport->request(PUT => '/v2/x', text => ['line']) },
    'text',
    qr/\A'text' must not be empty\z/,
    'text that is a list'
  );
  refused(
    sub { $transport->request(POST => '/x', form => 'a=b') },
    'form',
    qr/\A'form' must be a hash or a list of pairs\z/,
    'a form that is text'
  );
  refused(
    sub { $transport->request(POST => '/x', form => {}, json => {}) },
    'json', qr/\AOnly one of 'form', 'json' and 'text' can be the body\z/,
    'two bodies'
  );
  refused(
    sub { $transport->request(POST => '/x', json => {}, text => 'x') },
    'text',
    qr/\AOnly one of/,
    'two other bodies'
  );
  refused(
    sub { $transport->request(POST => '/x', body => 'x') },
    'body',
    qr/\AUnknown option 'body'\z/,
    'an unknown option'
  );
  is(scalar @wire, 0, 'nothing was sent for a refused body');
};

subtest 'a length for a request that has no body' => sub {
  my $transport = accepting();
  for my $method (qw(POST PUT PATCH)) {
    $transport->request($method => '/v2/zones/example.com/suspend');
    is($wire[-1]->header('Content-Length'), 0, "$method says its length is 0");
  }
  for my $method (qw(GET HEAD DELETE)) {
    $transport->request($method => '/v2/zones/example.com');
    is($wire[-1]->header('Content-Length'), undef, "$method says nothing");
  }
  $transport->request(POST => '/x', form => { a => 1 });
  isnt($wire[-1]->header('Content-Length'), 0, 'a body is not given a length of 0');
  $transport->request(POST => '/clearcache', form => []);
  is($wire[-1]->header('Content-Length'), 0,   'a form with nothing in it is');
  is($wire[-1]->content,                  q{}, 'and is sent as no body');
};

subtest 'an answer' => sub {
  my $transport = transport(
    sub {
      answer(
        200, '[{"Name":"example.com"}]',
        'Content-Type' => 'application/json; charset=UTF-8',
        Server         => 'Simple-DNS-Plus/9.1.117'
      );
    }
  );
  my $response = $transport->request(GET => '/v2/zones', query => { type => 'primary' });
  isa_ok($response, 'SimpleDNSPlus::Response');
  is($response->status,           200,                          'status');
  is($response->reason,           'OK',                         'reason');
  is($response->header('Server'), 'Simple-DNS-Plus/9.1.117',    'a header');
  is($response->content_type,     'application/json',           'content type');
  is($response->bytes,            '[{"Name":"example.com"}]',   'bytes');
  is($response->method,           'GET',                        'method');
  is($response->url,              "$URL/v2/zones?type=primary", 'url');
  is_deeply($response->json, [{ Name => 'example.com' }], 'json');

  my $empty = transport(sub { answer(204) })->request(DELETE => '/v2/cache');
  is($empty->status, 204, 'an answer with no body');
  is($empty->bytes,  q{}, 'has empty bytes');

  my $twice =
    transport(sub { answer(200, 'x', 'X-Note' => 'one', 'X-Note' => 'two') })->request(GET => q{/});
  is($twice->header('X-Note'), 'one, two', 'a header that comes twice keeps both values');
};

subtest 'an error status' => sub {
  my %said = (
    'Zone not found'                                                => 'Zone not found',
    "Zone not found\r\n"                                            => 'Zone not found',
    '*Error: zone does not exist*'                                  => 'zone does not exist',
    "*Error 404 Document Not Found*\r\n"                            => 'Document Not Found',
    "*Error: Record already exists*OK - Added A-record for www\r\n" => 'Record already exists',
    q{*Error: 'data' parameter is required*}                    => q{'data' parameter is required},
    'Failed to parse patch item 2: Failed to parse record data' =>
      'Failed to parse patch item 2: Failed to parse record data',
  );
  for my $body (sort keys %said) {
    my $error = error_of(
      sub {
        transport(sub { answer(406, $body) })->request(GET => '/addrecord');
      }
    );
    is(
      $error->message,
      "GET /addrecord failed with status 406: $said{$body}",
      'says: ' . $body =~ s/\s+\z//r
    );
  }

  my %unsaid = (
    'no body'     => q{},
    'only spaces' => "\r\n",
    'a page'      => '<!DOCTYPE HTML><html><body><h1>Not Found</h1></body></html>',
    'two lines'   => "first line\r\nsecond line",
    'a long line' => 'x' x 301,
  );
  for my $name (sort keys %unsaid) {
    my $error = error_of(
      sub {
        transport(sub { answer(404, $unsaid{$name}) })->request(GET => '/getzone');
      }
    );
    is(
      $error->message,
      'GET /getzone failed with status 404 (Not Found)',
      "$name: the status text is used"
    );
  }
  my $at_limit = error_of(
    sub {
      transport(sub { answer(400, 'x' x 300) })->request(GET => '/x');
    }
  );
  like($at_limit->message, qr/: x{300}\z/, 'a line of 300 characters is still quoted');

  my $transport =
    transport(sub { answer(404, 'Zone not found', 'Content-Type' => 'text/plain; charset=UTF-8') });
  my $error = error_of(
    sub { $transport->request(DELETE => ['v2', 'zones', 'gone.test'], query => { x => 1 }) });
  my $line = __LINE__ - 1;
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP');
  is($error->status, 404,                           'status');
  is($error->body,   'Zone not found',              'body');
  is($error->method, 'DELETE',                      'method');
  is($error->url,    "$URL/v2/zones/gone.test?x=1", 'url');
  is(
    $error->message,
    'DELETE /v2/zones/gone.test failed with status 404: Zone not found',
    'message has no query'
  );
  is($error->file, __FILE__, 'reported in the calling file');
  is($error->line, $line,    'at the calling line');

  my $no_reason = error_of(
    sub {
      transport(sub { HTTP::Response->new(404) })->request(GET => '/x');
    }
  );
  is(
    $no_reason->message,
    'GET /x failed with status 404 (Not Found)',
    'a missing reason is filled in'
  );
  my $empty_reason = error_of(
    sub {
      transport(sub { HTTP::Response->new(404, q{}) })->request(GET => '/x');
    }
  );
  is($empty_reason->message, 'GET /x failed with status 404 (Not Found)', 'and so is an empty one');
  my $unknown = error_of(
    sub {
      transport(sub { HTTP::Response->new(499) })->request(GET => '/x');
    }
  );
  is($unknown->message, 'GET /x failed with status 499 (no reason given)', 'a status nobody knows');

  my $utf8 = error_of(
    sub {
      transport(sub { answer(400, encode('UTF-8', 'señal')) })->request(GET => '/x');
    }
  );
  is($utf8->body, 'señal', 'the body is decoded');
};

subtest 'any_status' => sub {
  my $transport = transport(sub { answer(404, 'Zone not found') });
  my $response  = $transport->request(GET => '/v2/zones/gone.test', any_status => 1);
  isa_ok($response, 'SimpleDNSPlus::Response');
  is($response->status, 404,              'the status is there to read');
  is($response->text,   'Zone not found', 'and so is the body');
  ok(error_of(sub { $transport->request(GET => '/v2/zones/gone.test', any_status => 0) }),
    'false is as not given');
};

subtest 'a redirect is not followed' => sub {
  my $transport =
    transport(sub { answer(301, q{}, Location => 'http://elsewhere.example.net/index.html') });
  my $error = error_of(sub { $transport->request(GET => q{/}) });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP');
  is($error->status,  301, 'it is an error with its status');
  is(scalar @wire,    1,   'and one request went out');
  is($error->message, 'GET / failed with status 301 (Moved Permanently)', 'message');

  my $response = $transport->request(GET => q{/}, any_status => 1);
  is(
    $response->header('Location'),
    'http://elsewhere.example.net/index.html',
    'the target can be read'
  );

  @wire = ();
  error_of(sub { $transport->request(POST => '/updatezone', form => { zone => 'x' }) });
  is(scalar @wire, 1, 'a POST is not repeated elsewhere either');
};

subtest 'no answer' => sub {
  my $made_up = sub {
    my $response =
      answer(500, "Can't connect to dns.example.net:8053 (Connection refused)\n\nmore");
    $response->message("Can't connect to dns.example.net:8053\n (Connection refused) ");
    $response->header('Client-Warning' => 'Internal response');
    return $response;
  };
  my $error = error_of(
    sub { transport($made_up)->request(GET => '/zonelist', query => { listtype => 'xml' }) });
  my $line = __LINE__ - 1;
  isa_ok($error, 'SimpleDNSPlus::Error::Transport');
  is($error->method, 'GET',                        'method');
  is($error->url,    "$URL/zonelist?listtype=xml", 'url');
  is(
    $error->message,
    "No answer to GET $URL/zonelist?listtype=xml: Can't connect to dns.example.net:8053 (Connection refused)",
    'the message says why, on one line'
  );
  is($error->line, $line, 'reported at the calling line');
  ok(
    error_of(sub { transport($made_up)->request(GET => '/zonelist', any_status => 1) })
      ->isa('SimpleDNSPlus::Error::Transport'),
    'any_status does not hide it'
  );

  my $cut = sub {
    my $response = answer(200, '[{"Name":"exam');
    $response->header('X-Died' => 'read timeout at Protocol/http.pm line 480.');
    return $response;
  };
  my $cut_error = error_of(sub { transport($cut)->request(GET => '/v2/zones') });
  isa_ok($cut_error, 'SimpleDNSPlus::Error::Transport');
  like(
    $cut_error->message,
    qr{\ANo answer to GET \Q$URL\E/v2/zones: read timeout},
    'an answer cut short'
  );

  my $real_500 = error_of(
    sub {
      transport(sub { answer(500, 'Internal error') })->request(GET => '/x');
    }
  );
  isa_ok($real_500, 'SimpleDNSPlus::Error::HTTP', 'a 500 the server did send');

  my $other_warning = sub {
    my $response = answer(200, 'OK');
    $response->header('Client-Warning' => 'Something else');
    return $response;
  };
  is(transport($other_warning)->request(GET => '/x')->status,
    200, 'another warning of LWP is not a failure');
};

# The challenges are the ones the test servers send: every version for Basic, and 8.0 and
# 9.1 for Digest when their authentication option is set to it.
my $BASIC  = 'Basic realm="Simple DNS Plus"';
my $DIGEST = 'Digest realm="Simple DNS Plus", domain="http://dns.example.net:8053//", qop="auth", '
  . 'nonce="220C19B6320F83D5DED75CDE4BE578B6", opaque="12345678"';

sub basic_server {
  my ($username, $password) = @_;
  my $expected = 'Basic ' . encode_base64("$username:$password", q{});
  return sub {
    my ($request) = @_;
    return answer(200, 'welcome') if ($request->header('Authorization') // q{}) eq $expected;
    return answer(401, 'Unauthorized', 'WWW-Authenticate' => $BASIC);
  };
}

sub digest_fields {
  my ($header) = @_;
  my %fields = $header =~ /(\w+)="?([^",]+)"?/g;
  return \%fields;
}

sub digest_server {
  my ($username, $password) = @_;
  return sub {
    my ($request) = @_;
    my $given = $request->header('Authorization') // q{};
    return answer(401, q{}, 'WWW-Authenticate' => $DIGEST) if $given !~ /\ADigest /;
    my $sent    = digest_fields($given);
    my $secret  = md5_hex(join q{:}, $username,        'Simple DNS Plus', $password);
    my $subject = md5_hex(join q{:}, $request->method, $request->uri->path_query);
    my $proof   = md5_hex(join q{:}, $secret,          @{$sent}{qw(nonce nc cnonce qop)}, $subject);
    my $is_good =
         $sent->{username} eq $username
      && $sent->{response} eq $proof
      && $sent->{opaque} eq '12345678';
    return $is_good ? answer(200, 'welcome') : answer(401, q{}, 'WWW-Authenticate' => $DIGEST);
  };
}

subtest 'Basic authentication' => sub {
  my $transport =
    transport(basic_server('admin', 'secret'), username => 'admin', password => 'secret');
  is($transport->request(GET => '/zonelist')->text, 'welcome', 'the right password gets in');
  is(scalar @wire,                                  2,         'in two requests');
  is($wire[0]->header('Authorization'),             undef,     'the first one carries no password');
  like($wire[1]->header('Authorization'), qr/\ABasic /, 'the second answers the challenge');

  @wire = ();
  $transport->request(POST => '/updatezone', form => { zone => 'example.com' });
  is(scalar @wire, 1, 'the next request is sent with the password at once');

  my $wrong = transport(basic_server('admin', 'secret'), username => 'admin', password => 'guess');
  my $error = error_of(sub { $wrong->request(GET => '/zonelist') });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP');
  is($error->status, 401, 'a wrong password is a 401');
  is($error->message,
    'GET /zonelist failed with status 401: the server refused the user name and password',
    'message');
  is(scalar @wire, 2, 'it is tried once and not again');
  unlike("$error", qr/guess/, 'the password is not in the error');

  my $anonymous = transport(basic_server('admin', 'secret'));
  my $asked     = error_of(sub { $anonymous->request(GET => '/zonelist') });
  is(
    $asked->message,
    'GET /zonelist failed with status 401: the server asks for a user name and password',
    'without a user name the message says what is missing'
  );
  is(scalar @wire, 1, 'and one request went out');

  my $no_password = transport(basic_server('admin', q{}), username => 'admin');
  is($no_password->request(GET => '/zonelist')->text,
    'welcome', 'a user name without a password is sent with an empty one');

  my $name_only = transport(basic_server('admin', 'secret'), username => 'admin');
  like(
    error_of(sub { $name_only->request(GET => '/zonelist') })->message,
    qr/the server refused the user name and password\z/,
    'and a refusal of it says so'
  );
};

subtest 'Digest authentication' => sub {
  my $transport =
    transport(digest_server('admin', 'secret'), username => 'admin', password => 'secret');
  is($transport->request(GET => '/v2/zones', query => { type => 'primary' })->text,
    'welcome', 'the right password gets in');
  is(scalar @wire,                      2,     'in two requests');
  is($wire[0]->header('Authorization'), undef, 'the first one carries nothing');
  my $sent = digest_fields($wire[1]->header('Authorization'));
  is($sent->{uri},   '/v2/zones?type=primary',           'the proof names the path and query');
  is($sent->{nonce}, '220C19B6320F83D5DED75CDE4BE578B6', 'and the nonce of the server');
  unlike($wire[1]->header('Authorization'), qr/secret/, 'the password itself is never sent');

  @wire = ();
  is($transport->request(PUT => '/v2/zones/example.com', json => {})->text,
    'welcome', 'a second request gets in');
  is(scalar @wire, 1, 'at once');

  my $wrong = transport(digest_server('admin', 'secret'), username => 'admin', password => 'guess');
  my $error = error_of(sub { $wrong->request(GET => '/v2/zones') });
  is($error->status, 401, 'a wrong password is a 401');
  is(scalar @wire,   2,   'tried once and not again');
};

# A server that asks for what its header says, whatever it is sent.
sub asking_for {
  my (@challenges) = @_;
  return sub {
    answer(401, q{}, map { ('WWW-Authenticate' => $_) } @challenges);
  };
}

sub refusal_from {
  my ($server, %arguments) = @_;
  my $transport = transport($server, %arguments);
  return error_of(sub { $transport->request(GET => '/zonelist') });
}

subtest 'an authentication the module does not have' => sub {
  my %admin = (username => 'admin', password => 'secret');
  my $start = 'GET /zonelist failed with status 401: ';
  my $only  = ' authentication, and this module does Basic and Digest only';

  # What a server set to "Integrated Windows authentication" answers, seen on 6.0.
  my $error = refusal_from(asking_for('Negotiate', 'NTLM'), %admin);
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP');
  is($error->status, 401, 'it is a 401');
  is(
    $error->message,
    "${start}the server asks for Negotiate or NTLM$only",
    'that names what the server asks for'
  );
  is(
    refusal_from(asking_for('Negotiate', 'NTLM'))->message,
    "${start}the server asks for Negotiate or NTLM$only",
    'the same without a user name'
  );
  is(
    refusal_from(asking_for('Negotiate, NTLM'), %admin)->message,
    "${start}the server asks for Negotiate or NTLM$only",
    'and with both in one header'
  );

  is(
    refusal_from(asking_for('Bearer realm="the api, version 2", error="invalid_token"'), %admin)
      ->message,
    "${start}the server asks for Bearer$only",
    'the parameters of a challenge are not taken for more of them'
  );

  my $refused = "${start}the server refused the user name and password";
  is(refusal_from(asking_for('Negotiate', $BASIC), %admin)->message,
    $refused, 'a server that takes Basic as well has refused the password');
  is(refusal_from(asking_for('NTLM', 'BASIC realm="Simple DNS Plus"'), %admin)->message,
    $refused, 'in whatever case it writes Basic');
  is(refusal_from(asking_for($DIGEST), %admin)->message,
    $refused, 'and so has one that takes Digest');
  is(refusal_from(asking_for(), %admin)->message,
    $refused, 'and one that does not say what it takes');
  is(
    refusal_from(asking_for())->message,
    "${start}the server asks for a user name and password",
    'or it asks for one, when none was given'
  );
};

subtest 'the password goes to the server only' => sub {
  my $elsewhere = sub {
    my ($request) = @_;
    return answer(401, q{}, 'WWW-Authenticate' => $BASIC) if !$request->header('Authorization');
    return answer(200, 'leaked');
  };
  my $transport = transport($elsewhere, username => 'admin', password => 'secret');
  my $request   = HTTP::Request->new(GET => 'http://other.example.net:8053/zonelist');
  my $response  = $transport->user_agent->request($request);
  is($response->code, 401, 'another host that asks for it is not given it');
  is(scalar(grep { $_->header('Authorization') } @wire), 0, 'no request carried it');
};

done_testing;
