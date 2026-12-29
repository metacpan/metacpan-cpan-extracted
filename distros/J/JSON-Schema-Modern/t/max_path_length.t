# vim: set ft=perl ts=8 sts=2 sw=2 tw=100 et :
use strictures 2;
use 5.020;
use stable 0.031 'postderef';
use experimental 'signatures';
no autovivification warn => qw(fetch store exists delete);
use if "$]" >= 5.022, experimental => 're_strict';
no if "$]" >= 5.031009, feature => 'indirect';
no if "$]" >= 5.033001, feature => 'multidimensional';
no if "$]" >= 5.033006, feature => 'bareword_filehandles';
no if "$]" >= 5.041009, feature => 'smartmatch';
no feature 'switch';
use open ':std', ':encoding(UTF-8)'; # force stdin, stdout, stderr into utf8

use lib 't/lib';
use Helper;

my $js = JSON::Schema::Modern->new(max_path_length => 30);

is_equal(
  $js->evaluate(
    {},
    { patternProperties => { ('x'x31) => true } },
  )->TO_JSON,
  {
    valid => false,
    errors => [
      {
        keywordLocation => '/patternProperties/'.('x'x31),
        error => 'EXCEPTION: maximum schema path length (30) exceeded',
      },
    ],
  },
  'traversal is halted when the schema path gets too long',
);

is_equal(
  $js->evaluate(
    { ('x'x31) => 1 },
    { additionalProperties => { type => 'number' } },
  )->TO_JSON,
  {
    valid => false,
    errors => [
      {
        instanceLocation => '/'.('x'x31),
        keywordLocation => '/additionalProperties',
        error => 'EXCEPTION: maximum data path length (30) exceeded',
      },
    ],
  },
  'evaluation is halted when the data path gets too long',
);

done_testing;
