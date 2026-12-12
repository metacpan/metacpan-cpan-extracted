use 5.014;
use warnings;

use HTTP::Response;
use Test::More;

use SimpleDNSPlus;

my @wire;

sub client {
  my ($status, $body, %arguments) = @_;
  my $dns = SimpleDNSPlus->new(url => 'http://dns.example.net:8053/', %arguments);
  $dns->user_agent->add_handler(
    request_send => sub {
      push @wire, $_[0];
      return HTTP::Response->new($status, undef, ['Content-Type' => 'application/json'], $body);
    }
  );
  @wire = ();
  return $dns;
}

subtest 'new' => sub {
  my $dns = SimpleDNSPlus->new(
    url      => 'http://dns.example.net:8053/',
    username => 'admin',
    password => 'secret',
    timeout  => 7
  );
  isa_ok($dns, 'SimpleDNSPlus');
  is($dns->url, 'http://dns.example.net:8053', 'url');
  isa_ok($dns->user_agent, 'SimpleDNSPlus::UserAgent');
  is($dns->user_agent->timeout, 7, 'the timeout reaches the user agent');

  my $error = eval { SimpleDNSPlus->new(username => 'admin'); 1 } ? undef : $@;
  my $line  = __LINE__ - 1;
  isa_ok($error, 'SimpleDNSPlus::Error::Invalid');
  is($error->argument, 'url',    'a missing address is refused');
  is($error->line,     $line,    'at the line that called new');
  is($error->file,     __FILE__, 'of this file');

  my $unknown =
    eval { SimpleDNSPlus->new(url => 'http://dns.example.net', pasword => 'secret'); 1 }
    ? undef
    : $@;
  is($unknown->message, q{Unknown argument 'pasword'}, 'a misspelled argument is refused');
};

subtest 'request' => sub {
  my $dns      = client(200, '[{"Name":"example.com","Type":"primary"}]');
  my $response = $dns->request(GET => '/v2/zones', query => { type => 'primary' });
  isa_ok($response, 'SimpleDNSPlus::Response');
  is($wire[0]->method, 'GET',                                               'method');
  is($wire[0]->uri,    'http://dns.example.net:8053/v2/zones?type=primary', 'address');
  is_deeply($response->json, [{ Name => 'example.com', Type => 'primary' }], 'the answer');

  $dns->request(PUT => ['v2', 'zones', 'example.com'], json => { Type => 'Primary' });
  is($wire[1]->uri, 'http://dns.example.net:8053/v2/zones/example.com', 'a path given in parts');
  is($wire[1]->content, '{"Type":"Primary"}',                           'a body');
};

subtest 'errors come out at the calling line' => sub {
  my $dns   = client(404, 'Zone not found');
  my $error = eval { $dns->request(GET => '/v2/zones/gone.test'); 1 } ? undef : $@;
  my $line  = __LINE__ - 1;
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP');
  is($error->status, 404, 'status');
  is(
    "$error",
    'GET /v2/zones/gone.test failed with status 404: Zone not found at '
      . __FILE__
      . " line $line.\n",
    'as text'
  );

  my $refused = eval { $dns->request(OPTIONS => '/zonelist'); 1 } ? undef : $@;
  isa_ok($refused, 'SimpleDNSPlus::Error::Invalid');
  is($refused->line, __LINE__ - 2, 'a refused request too');
};

done_testing;
