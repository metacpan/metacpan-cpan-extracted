use 5.014;
use warnings;
use utf8;

use Encode qw(encode);
use Test::More;

use SimpleDNSPlus::Response;

sub response { return SimpleDNSPlus::Response->new(status => 200, @_) }

sub parse_error {
  my ($response) = @_;
  my $error = eval { $response->json; 1 } ? undef : $@;
  return $error;
}

subtest 'what it was built with' => sub {
  my $response = SimpleDNSPlus::Response->new(
    status  => 404,
    reason  => 'Not Found',
    headers =>
      { 'Content-Type' => 'text/plain; charset=UTF-8', Server => 'Simple-DNS-Plus/8.0.110.0' },
    bytes  => 'Zone not found',
    method => 'GET',
    url    => 'http://dns.example.net:8053/v2/zones/nonexistent.test',
  );
  is($response->status, 404,                                                     'status');
  is($response->reason, 'Not Found',                                             'reason');
  is($response->bytes,  'Zone not found',                                        'bytes');
  is($response->method, 'GET',                                                   'method');
  is($response->url,    'http://dns.example.net:8053/v2/zones/nonexistent.test', 'url');

  my $bare = SimpleDNSPlus::Response->new(status => 204);
  is($bare->bytes,            q{},   'no body is an empty one');
  is($bare->text,             q{},   'and an empty text');
  is($bare->header('Server'), undef, 'no headers is fine');
};

subtest 'is_success' => sub {
  my %expected = (199 => 0, 200 => 1, 204 => 1, 299 => 1, 300 => 0, 301 => 0, 404 => 0, 500 => 0);
  for my $status (sort keys %expected) {
    my $response = SimpleDNSPlus::Response->new(status => $status);
    is($response->is_success ? 1 : 0, $expected{$status}, "status $status");
  }
};

subtest 'header' => sub {
  my $response = response(
    headers => {
      'Content-Type' => 'text/xml',
      'SERVER'       => 'Simple-DNS-Plus/5.2.129.0',
      'Set-Cookie'   => ['a=1', 'b=2'],
    }
  );
  is($response->header('Content-Type'), 'text/xml',                  'as it was written');
  is($response->header('content-type'), 'text/xml',                  'in lower case');
  is($response->header('Server'),       'Simple-DNS-Plus/5.2.129.0', 'given in upper case');
  is($response->header('Set-Cookie'),   'a=1, b=2',                  'several values are joined');
  is($response->header('X-Missing'),    undef,                       'a missing header is undef');

  my $twice = response(headers => { 'X-One' => 'first', 'x-one' => 'second' });
  is(join(q{,}, sort split /, /, $twice->header('X-One')), 'first,second', 'two spellings add up');
};

subtest 'content_type' => sub {
  my %expected = (
    'text/plain; charset=utf-8'       => 'text/plain',
    'Text/XML'                        => 'text/xml',
    ' application/json ;charset=utf8' => 'application/json',
  );
  for my $header (sort keys %expected) {
    my $response = response(headers => { 'Content-Type' => $header });
    is($response->content_type, $expected{$header}, "from '$header'");
  }
  is(response()->content_type, q{}, 'empty when the answer names none');
};

subtest 'text' => sub {
  my $words = 'señal ñandú €';
  my $utf8  = encode('UTF-8', $words);

  is(response(bytes => $utf8)->text, $words, 'UTF-8 when no character set is named');
  is(response(bytes => $utf8, headers => { 'Content-Type' => 'text/plain; charset=utf-8' })->text,
    $words, 'UTF-8 when it is named, as 5.0 writes it');
  is(
    response(bytes => $utf8, headers => { 'Content-Type' => 'text/plain; charset=klingon' })->text,
    $words,
    'UTF-8 when the character set is not known'
  );

  my $latin = encode('ISO-8859-1', 'señal');
  is(
    response(bytes => $latin, headers => { 'Content-Type' => 'text/plain;charset=ISO-8859-1' })
      ->text,
    'señal',
    'another character set when it is named'
  );
  is(
    response(bytes => $latin, headers => { 'Content-Type' => 'text/plain; charset="iso-8859-1"' })
      ->text,
    'señal',
    'a quoted character set'
  );
  is(
    response(bytes => $latin, headers => { 'Content-Type' => 'text/plain; Charset=ISO-8859-1' })
      ->text,
    'señal',
    'whatever the case of the word'
  );

  is(response(bytes => "\xEF\xBB\xBFzone")->text, 'zone', 'a byte order mark is dropped');
  is(response(bytes => "bad \xFF byte")->text,    "bad \x{FFFD} byte", 'a wrong byte is replaced');

  my $response = response(bytes => $utf8);
  is($response->text,  $words, 'asked once');
  is($response->text,  $words, 'asked twice');
  is($response->bytes, $utf8,  'the bytes are left as they came');
};

subtest 'json' => sub {
  is_deeply(
    response(bytes => '[{"Name":"example.com","Type":"primary"}]')->json,
    [{ Name => 'example.com', Type => 'primary' }],
    'a list'
  );
  is_deeply(response(bytes => '{"Serial":2026120904}')->json, { Serial => 2026120904 },
    'an object');
  is(response(bytes => '2026120904')->json, 2026120904, 'a bare number, as a new serial comes');
  is(response(bytes => '"text"')->json,     'text',     'a bare string');

  my $text = response(bytes => encode('UTF-8', '{"IDN":"ñandú.example"}'))->json;
  is($text->{IDN}, 'ñandú.example', 'text is decoded from UTF-8');

  is(response(bytes => q{})->json,         undef, 'undef for an empty body');
  is(response(bytes => " \r\n")->json,     undef, 'undef for a body of spaces');
  is(response(bytes => 'null')->json,      undef, 'undef for null');
  is(response(bytes => 'false')->json + 0, 0,     'false');

  my @in_list = (response(bytes => q{})->json);
  is(scalar @in_list, 1, 'one undef in a list, so that the values after it stay in place');

  my @header_in_list = (response()->header('Server'));
  is(scalar @header_in_list, 1, 'and the same for a missing header');
};

subtest 'json that is not' => sub {
  my $not_json = response(bytes => 'Zone not found');
  my $error    = eval { $not_json->json; 1 } ? undef : $@;
  my $line     = __LINE__ - 1;
  isa_ok($error, 'SimpleDNSPlus::Error::Parse');
  like($error->message, qr/\AThe answer is not valid JSON: \S/, 'message');
  unlike($error->message, qr/ line \d+/, 'without a place inside JSON::PP');
  is($error->line, $line, 'reported at the calling line');

  isa_ok(parse_error(response(bytes => '{"Name":')), 'SimpleDNSPlus::Error::Parse', 'cut short');
};

done_testing;
