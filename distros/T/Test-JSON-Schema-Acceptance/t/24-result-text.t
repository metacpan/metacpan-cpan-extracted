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

my $accepter = Test::JSON::Schema::Acceptance->new(test_dir => 't/tests/result-text');

$accepter->acceptance(
  validate_data => sub ($schema, $data, %) {
    return 1; # all schemas evaluate to true here
  },
);

like(
  ($accepter->results_text =~ s/^.*(^filename)/$1/rms),
  <<'TEXT',
filename                                      incompatible  pass  todo-fail  fail
---------------------------------------------------------------------------------
a-really-long-filename-no-really-its-really-long.json    0     1          0     0
---------------------------------------------------------------------------------
TOTAL                                                    0     1          0     0
TEXT
  'results table with a long filename looks correct',
);

done_testing;
