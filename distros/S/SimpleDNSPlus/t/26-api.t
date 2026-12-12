use 5.014;
use warnings;

use HTTP::Response;
use JSON::PP ();
use Test::More;

use SimpleDNSPlus::API::V1;
use SimpleDNSPlus::API::V2;
use SimpleDNSPlus::Transport;

# The two classes that put a question in the way of each API, on a transport that is
# answered here.

my @wire;

# Each request gets the next answer, [$status, $body], and the last one goes on answering.
sub transport_answering {
  my (@answers) = @_;
  my $transport = SimpleDNSPlus::Transport->new(url => 'http://dns.example.net:8053');
  @wire = ();
  $transport->user_agent->add_handler(
    request_send => sub {
      push @wire, $_[0];
      my $answer = @answers > 1 ? shift @answers : $answers[0];
      return HTTP::Response->new($answer->[0], undef, [], $answer->[1]);
    }
  );
  return $transport;
}

sub sent {
  my ($request) = @_;
  return join q{ }, $request->method, $request->uri->path_query, $request->content;
}

sub error_of {
  my ($code) = @_;
  my $error = eval { $code->(); 1 } ? undef : $@;
  return $error;
}

subtest 'v1: a command that reads' => sub {
  my $api = SimpleDNSPlus::API::V1->new(transport => transport_answering([200, "example.com\r\n"]));
  my $response = $api->ask('zonelist');
  isa_ok($response, 'SimpleDNSPlus::Response');
  is($response->text, "example.com\r\n", 'the answer');
  is(sent($wire[0]),  'GET /zonelist ',  'the command is the path');

  $api->ask('getzone', zone => 'two words.test', version => undef, format => 'text');
  is(
    sent($wire[1]),
    'GET /getzone?zone=two%20words.test&format=text ',
    'its parameters go in the address, in their order, without the ones that have no value'
  );

  my $failing = SimpleDNSPlus::API::V1->new(transport => transport_answering([406, '*Error: no*']));
  isa_ok(error_of(sub { $failing->ask('getzone') }), 'SimpleDNSPlus::Error::HTTP', 'a refusal');
};

subtest 'v1: a command that answers in XML' => sub {
  my $xml  = '<zones><zone name="example.com" type="primary" /></zones>';
  my $api  = SimpleDNSPlus::API::V1->new(transport => transport_answering([200, $xml]));
  my $root = $api->xml('zonelist', listtype => 'xml');
  isa_ok($root, 'SimpleDNSPlus::XML::Element');
  is(($root->children('zone'))[0]->attribute('name'), 'example.com', 'read');
  is(sent($wire[0]), 'GET /zonelist?listtype=xml ',                  'asked for like any other');

  my $plain = SimpleDNSPlus::API::V1->new(transport => transport_answering([200, 'example.com']));
  isa_ok(error_of(sub { $plain->xml('zonelist') }),
    'SimpleDNSPlus::Error::Parse', 'what is not XML');
};

subtest 'v1: a command that changes' => sub {
  my $api = SimpleDNSPlus::API::V1->new(transport => transport_answering([200, 'OK']));
  my $response =
    $api->change('updatezone', zone => 'example.com', data => "\$TTL 60\r\n", zonegroup => undef);
  is($response->text, 'OK', 'the answer');
  is(
    sent($wire[0]),
    'POST /updatezone zone=example.com&data=%24TTL%2060%0D%0A',
    'goes as a POST with its parameters in a form, and nothing in the address'
  );
  is($wire[0]->content_type, 'application/x-www-form-urlencoded', 'which says what it is');
};

subtest 'v1: what may not be there' => sub {
  my $api = SimpleDNSPlus::API::V1->new(transport => transport_answering([200, '<zonestatus />']));
  is(
    $api->look_up('zonestatus', zone => 'example.com')->text,
    '<zonestatus />',
    'when it is, the answer'
  );
  is(sent($wire[0]), 'GET /zonestatus?zone=example.com ', 'asked for as a GET');

  my $without = SimpleDNSPlus::API::V1->new(transport => transport_answering([404, 'Not Found']));
  is($without->look_up('zonestatus', zone => 'gone.test'), undef, 'when it is not, nothing');
  is_deeply([$without->look_up('zonestatus', zone => 'gone.test')], [], 'in a list too');

  my $failing = SimpleDNSPlus::API::V1->new(transport => transport_answering([500, 'Oops']));
  my $error   = error_of(sub { $failing->look_up('zonestatus', zone => 'example.com') });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'any other failure');
  is($error->status, 500, 'with its status');
};

subtest 'v2: requests' => sub {
  my $api      = SimpleDNSPlus::API::V2->new(transport => transport_answering([204, q{}]));
  my $response = $api->request(POST => ['zones', 'two words.test', 'suspend']);
  isa_ok($response, 'SimpleDNSPlus::Response');
  is(
    sent($wire[0]),
    'POST /v2/zones/two%20words.test/suspend ',
    'the path goes under /v2, each part escaped'
  );

  $api->request(PUT => ['zones', 'example.com'], json => { Type => 'Primary' });
  is(
    sent($wire[1]),
    'PUT /v2/zones/example.com {"Type":"Primary"}',
    'with the options of the transport'
  );
};

subtest 'v2: answers in JSON' => sub {
  my $json = '{"Name":"example.com","Suspended":true,"More":[false,null,1,"a"]}';
  my $api =
    SimpleDNSPlus::API::V2->new(transport => transport_answering([200, $json], [200, "[$json]"]));
  my %plain = (Name => 'example.com', Suspended => 1, More => [0, undef, 1, 'a']);

  is_deeply($api->data(['zones', 'example.com'], x => 1),
    \%plain, 'data, with 1 and 0 for true and false');
  is(sent($wire[0]), 'GET /v2/zones/example.com?x=1 ', 'asked for with a query');
  is_deeply([$api->list(['zones'])], [\%plain], 'a list, as its items');
  is_deeply($api->data(['zones']),   [\%plain], 'which data gives as it is');

  my $object = SimpleDNSPlus::API::V2->new(transport => transport_answering([200, $json]));
  is_deeply($object->object(['zones', 'example.com']), \%plain, 'an object');
  my $exact = $object->exact_object(['zones', 'example.com'], x => 1);
  ok(JSON::PP::is_bool($exact->{Suspended}), 'an exact object keeps what JSON calls true');
  ok(JSON::PP::is_bool($exact->{More}[0]),   'and false, at any depth');
  is(sent($wire[-1]), 'GET /v2/zones/example.com?x=1 ', 'and takes a query too');

  my %not  = ('a list' => sub { $object->list(['zones', 'x']) });
  my $list = SimpleDNSPlus::API::V2->new(transport => transport_answering([200, '[1,2]']));
  $not{'an object'} = sub { $list->object(['zones', 'x']) };
  for my $expected (sort keys %not) {
    my $error = error_of($not{$expected});
    isa_ok($error, 'SimpleDNSPlus::Error::Parse', "what is not $expected");
    is($error->message, "The answer to GET /v2/zones/x is not $expected", 'says so');
  }
  my $both = SimpleDNSPlus::API::V2->new(transport => transport_answering([200, "[$json,7]"]));
  my @exact_items = $both->exact_list(['zonegroups'], x => 1);
  ok(JSON::PP::is_bool($exact_items[0]{Suspended}), 'an exact list keeps what JSON calls true');
  is($exact_items[1], 7,                         'and has every item');
  is(sent($wire[-1]), 'GET /v2/zonegroups?x=1 ', 'it takes a query too');
  is_deeply([$both->list(['zonegroups'])], [\%plain, 7], 'where a list has 1 and 0');
  my $list_error = error_of(sub { $object->exact_list(['zones', 'x']) });
  is($list_error->message, 'The answer to GET /v2/zones/x is not a list', 'what is not a list');

  my $changing = SimpleDNSPlus::API::V2->new(transport => transport_answering([200, $json]));
  is_deeply($changing->put(['zones', 'x', 'dnsseckeys', 'k'], { Notes => 'n' }),
    \%plain, 'what is put gives what the server says has become of it, with 1 and 0');
  is(sent($wire[-1]), 'PUT /v2/zones/x/dnsseckeys/k {"Notes":"n"}', 'and is sent as JSON');
  my $put_error = error_of(sub { $list->put(['zones', 'x'], {}) });
  isa_ok($put_error, 'SimpleDNSPlus::Error::Parse', 'an answer to it that is not an object');
  is($put_error->message, 'The answer to PUT /v2/zones/x is not an object', 'says so');

  my $exact_error = error_of(sub { $list->exact_object(['zones', 'x']) });
  is(
    $exact_error->message,
    'The answer to GET /v2/zones/x is not an object',
    'for an exact object too'
  );
};

subtest 'v2: what may not be there' => sub {
  my $api =
    SimpleDNSPlus::API::V2->new(transport => transport_answering([200, '{"Suspended":false}']));
  is_deeply($api->look_up(['zones', 'example.com']), { Suspended => 0 }, 'when it is, its data');
  is(sent($wire[0]), 'GET /v2/zones/example.com ', 'asked for as a GET');

  my $without =
    SimpleDNSPlus::API::V2->new(transport => transport_answering([404, 'Zone not found']));
  is($without->look_up(['zones', 'gone.test']), undef, 'when it is not, nothing');

  my $failing = SimpleDNSPlus::API::V2->new(transport => transport_answering([500, 'Oops']));
  my $error   = error_of(sub { $failing->look_up(['zones', 'example.com']) });
  isa_ok($error, 'SimpleDNSPlus::Error::HTTP', 'any other failure');
  is($error->status, 500, 'with its status');
};

done_testing;
