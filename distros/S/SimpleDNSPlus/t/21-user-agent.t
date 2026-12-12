use 5.014;
use warnings;

use Test::More;
use URI;

use SimpleDNSPlus::UserAgent;

my $server_uri = URI->new('http://dns.example.net:8053/zonelist');
my $realm      = 'Simple DNS Plus';

sub agent {
  return SimpleDNSPlus::UserAgent->new(
    server   => 'dns.example.net:8053',
    username => 'admin',
    password => 'secret',
    @_,
  );
}

subtest 'it is an LWP::UserAgent' => sub {
  my $agent = agent(timeout => 42, agent => 'Tester/1.0');
  isa_ok($agent, 'LWP::UserAgent');
  is($agent->timeout, 42,           'the options of LWP::UserAgent are passed on');
  is($agent->agent,   'Tester/1.0', 'all of them');
};

subtest 'the user name and password go to the server they are for' => sub {
  is_deeply(
    [agent()->get_basic_credentials($realm, $server_uri, 0)],
    ['admin', 'secret'],
    'given to the server'
  );
  is_deeply(
    [agent()->get_basic_credentials('Any other realm', $server_uri, 0)],
    ['admin', 'secret'],
    'whatever the realm'
  );
  is_deeply(
    [agent(server => 'DNS.Example.NET:8053')->get_basic_credentials($realm, $server_uri, 0)],
    ['admin', 'secret'],
    'whatever the case of the host name'
  );
  is_deeply(
    [agent(password => undef)->get_basic_credentials($realm, $server_uri, 0)],
    ['admin', q{}],
    'a missing password is an empty one'
  );
};

subtest 'and to nobody else' => sub {
  for my $other (
    'http://dns.example.net:8054/',
    'http://other.example.net:8053/',
    'http://dns.example.net/'
    )
  {
    is_deeply([agent()->get_basic_credentials($realm, URI->new($other), 0)], [], "not to $other");
  }
  is_deeply([agent()->get_basic_credentials($realm, $server_uri, 1)], [], 'not to a proxy');
  is_deeply([agent(username => undef)->get_basic_credentials($realm, $server_uri, 0)],
    [], 'nothing when there is no user name');
};

subtest 'what LWP::UserAgent holds still works for the rest' => sub {
  my $agent = agent();
  $agent->credentials('other.example.net:80', 'Other realm', 'someone', 'else');
  is_deeply(
    [$agent->get_basic_credentials('Other realm', URI->new('http://other.example.net/'), 0)],
    ['someone', 'else'],
    'credentials set with LWP are found'
  );
};

done_testing;
