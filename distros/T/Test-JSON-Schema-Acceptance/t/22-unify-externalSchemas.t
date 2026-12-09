# vim: set ts=8 sts=2 sw=2 tw=100 et :
use strict;
use warnings;
use 5.020;
use strictures 2;
use stable 0.031 'postderef';
use experimental 'signatures';
no autovivification warn => qw(fetch store exists delete);
use if "$]" >= 5.022, experimental => 're_strict';
no if "$]" >= 5.031009, feature => 'indirect';
no if "$]" >= 5.033001, feature => 'multidimensional';
no if "$]" >= 5.033006, feature => 'bareword_filehandles';
no if "$]" >= 5.041009, feature => 'smartmatch';

use Test::JSON::Schema::Acceptance;
use lib 't/lib';
use Helper;

my $accepter = Test::JSON::Schema::Acceptance->new(test_dir => 't/tests/externalSchemas');
my %additional_resources;

$accepter->acceptance(
  validate_data => sub ($schema, $data, %) {
    return 1; # all schemas evaluate to true here
  },
  add_resource => sub ($uri, $schema, %options) {
    $additional_resources{$uri} = $schema;
  },
);

cmp_result(
  \%additional_resources,
  { 'http://localhost:1234/external.json' => { description => 'external schema', type => 'null' } },
  'schemas under "externalSchemas" are passed to "add_resource" sub for each test',
);

done_testing;
