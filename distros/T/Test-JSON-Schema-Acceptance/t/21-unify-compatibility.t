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
use SchemaParser;
use Helper;

my $accepter;
my $line;
my $parser = SchemaParser->new;

my $sub = sub {
  $accepter->acceptance(sub ($schema, $data_string, %) {
    return $parser->validate_json_string($data_string, $schema);
  # we didn't adjust level, so test appears to originate where the subref ends
  }); $line = __LINE__ - ($::use_block_end ? 0 : 3);
};

sub compatibility_test ($spec_version, $test_count) {
  $accepter = Test::JSON::Schema::Acceptance->new(specification => $spec_version, test_dir => 't/tests/compatibility');
  my $events = intercept(\&$sub);

  my @bool_tests = grep $_->isa('Test2::Event::Ok') && $_->name =~ /boolean type matches booleans/,
    @$events;
  is(@bool_tests, $test_count, 'found all the tests that are compatible with ', $spec_version);

  cmp_deeply(
    \@bool_tests,
    array_each(methods(
      pass => 1,
      effective_pass => 1,
      trace => methods(
        frame => [ 'main', __FILE__, $line, 'Test::JSON::Schema::Acceptance::acceptance' ],
      ),
    )),
    'tests pass for checking schemas that test for boolean type',
  )
  or diag "all failing tests:\n", join("\n", failing_test_names($events));

  my $incompatible = $spec_version eq 'draft7' ? 2 : 0;
  my $pass = $spec_version eq 'draft7' ? 2 : 4;
  like(
    ($accepter->results_text =~ s/^.*(^filename)/$1/rms),
    <<"TEXT",
filename                           incompatible  pass  todo-fail  fail
----------------------------------------------------------------------
boolean.json                                  $incompatible     $pass          0     0
----------------------------------------------------------------------
TOTAL                                         $incompatible     $pass          0     0
TEXT
    'results table looks correct',
  );
}


subtest 'draft7: some tests are not compatible' => \&compatibility_test, 'draft7', 2;

subtest 'draft2020-12: all tests are compatible' => \&compatibility_test, 'draft2020-12', 4;

done_testing;
