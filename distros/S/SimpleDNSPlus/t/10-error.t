use 5.014;
use warnings;

use Test::More;

use SimpleDNSPlus::Error;
use SimpleDNSPlus::Error::HTTP;
use SimpleDNSPlus::Error::Invalid;
use SimpleDNSPlus::Error::Parse;
use SimpleDNSPlus::Error::Transport;
use SimpleDNSPlus::Error::Unsupported;

# Stands for module code: an error raised in here must be reported at the line that called it.
package SimpleDNSPlus::Local::Inner {
  sub raise { return SimpleDNSPlus::Error->throw(message => 'Deep failure') }
  sub outer { return raise() }
}

# Built at the top level of the file from a package of the module, so that there is no
# calling code outside the module to report.
my $without_place = do {

  package SimpleDNSPlus::Local::Top;    ## no critic (Modules::ProhibitMultiplePackages)
  SimpleDNSPlus::Error->new(message => 'Nowhere');
};

# Code of the top package, whose name has no "::" after it, and of a package that only
# starts with the same letters and is not part of the module.
my $in_top_package = do {

  package SimpleDNSPlus;    ## no critic (Modules::ProhibitMultiplePackages)
  sub { return SimpleDNSPlus::Error->new(message => 'From the top package') };
};
my ($in_other_package, $other_package_line) = do {

  package SimpleDNSPlusExtras;    ## no critic (Modules::ProhibitMultiplePackages)
  (sub { return SimpleDNSPlus::Error->new(message => 'From other code') }, __LINE__);
};

subtest 'the base class' => sub {
  my $error = SimpleDNSPlus::Error->new(message => 'Something failed');
  my $line  = __LINE__ - 1;

  isa_ok($error, 'SimpleDNSPlus::Error');
  is($error->message,   'Something failed',                                   'message');
  is($error->file,      __FILE__,                                             'file of the caller');
  is($error->line,      $line,                                                'line of the caller');
  is($error->as_string, 'Something failed at ' . __FILE__ . " line $line.\n", 'as_string');
  is("$error",          $error->as_string,                                    'used as a string');
  ok($error, 'true in a condition');
  like($error, qr/\ASomething failed at /, 'matches as a string');
  ok($error eq $error->as_string, 'compares as a string');

  is(SimpleDNSPlus::Error->new->message, 'Unknown error', 'default message');
};

subtest 'the message and the place' => sub {
  my $with_break = SimpleDNSPlus::Error->new(message => "Already complete\n");
  is("$with_break", "Already complete\n", 'a message that ends with a line break is left alone');

  my $placed = SimpleDNSPlus::Error->new(message => 'Placed', file => 'zone.pl', line => 7);
  is("$placed", "Placed at zone.pl line 7.\n", 'a given file and line are kept');

  is($without_place->file, undef,     'no file when all the callers are in the module');
  is("$without_place",     'Nowhere', 'an error without a place shows only its message');
};

subtest 'throw' => sub {
  my $thrown = eval { SimpleDNSPlus::Error->throw(message => 'Thrown'); 1 } ? undef : $@;
  my $line   = __LINE__ - 1;

  isa_ok($thrown, 'SimpleDNSPlus::Error');
  is($thrown->message, 'Thrown', 'message');
  is($thrown->line,    $line,    'line of the throw');

  my $deep      = eval { SimpleDNSPlus::Local::Inner::outer(); 1 } ? undef : $@;
  my $deep_line = __LINE__ - 1;
  is($deep->file, __FILE__,   'frames inside the module are skipped: file');
  is($deep->line, $deep_line, 'frames inside the module are skipped: line');

  my $from_top = $in_top_package->();
  my $top_line = __LINE__ - 1;
  is($from_top->line, $top_line, 'the top package is module code too');

  is($in_other_package->()->line, $other_package_line, 'a package with a similar name is not');
};

subtest 'Transport' => sub {
  my $error = SimpleDNSPlus::Error::Transport->new(
    message => 'Connection refused',
    method  => 'GET',
    url     => 'http://dns.example.net:8053/zonelist',
  );
  isa_ok($error, 'SimpleDNSPlus::Error');
  is($error->method, 'GET',                                  'method');
  is($error->url,    'http://dns.example.net:8053/zonelist', 'url');
  like("$error", qr/\AConnection refused at /, 'as a string');
  is(SimpleDNSPlus::Error::Transport->new->message, 'No answer from the server', 'default');
};

subtest 'HTTP' => sub {
  my $error = SimpleDNSPlus::Error::HTTP->new(
    status => 404,
    body   => 'Zone not found',
    method => 'DELETE',
    url    => 'http://dns.example.net:8053/v2/zones/example.com',
  );
  isa_ok($error, 'SimpleDNSPlus::Error');
  is($error->status,  404,                                                'status');
  is($error->body,    'Zone not found',                                   'body');
  is($error->method,  'DELETE',                                           'method');
  is($error->url,     'http://dns.example.net:8053/v2/zones/example.com', 'url');
  is($error->message, 'The server answered with status 404',              'default with a status');
  is(SimpleDNSPlus::Error::HTTP->new->message, 'The server answered with an error', 'default');
};

subtest 'Unsupported' => sub {
  my $error =
    SimpleDNSPlus::Error::Unsupported->new(operation => 'dnssec_keys', server_version => '5.0.125');
  isa_ok($error, 'SimpleDNSPlus::Error');
  is($error->operation,      'dnssec_keys', 'operation');
  is($error->server_version, '5.0.125',     'server_version');
  is(
    $error->message,
    q{'dnssec_keys' is not available on Simple DNS Plus 5.0.125},
    'default with both details'
  );
  is(
    SimpleDNSPlus::Error::Unsupported->new->message,
    'This operation is not available on Simple DNS Plus',
    'default with no details'
  );
};

subtest 'Invalid' => sub {
  my $error = SimpleDNSPlus::Error::Invalid->new(argument => 'ip');
  isa_ok($error, 'SimpleDNSPlus::Error');
  is($error->argument, 'ip',                                          'argument');
  is($error->message,  q{Invalid value for 'ip'},                     'default with an argument');
  is(SimpleDNSPlus::Error::Invalid->new->message, 'Invalid argument', 'default');
};

subtest 'Parse' => sub {
  my $error = SimpleDNSPlus::Error::Parse->new(line_number => 12);
  isa_ok($error, 'SimpleDNSPlus::Error');
  is($error->line_number, 12,                           'line_number');
  is($error->message,     'Unreadable text at line 12', 'default with a line');
  isnt($error->line, 12, 'line is the place in the code, not in the text');
  is(SimpleDNSPlus::Error::Parse->new->message, 'Unreadable text', 'default');
};

subtest 'a subclass is thrown as itself' => sub {
  my $thrown = eval { SimpleDNSPlus::Error::Invalid->throw(argument => 'zone'); 1 } ? undef : $@;
  isa_ok($thrown, 'SimpleDNSPlus::Error::Invalid');
  ok(!$thrown->isa('SimpleDNSPlus::Error::HTTP'), 'and not as a sibling');
};

done_testing;
