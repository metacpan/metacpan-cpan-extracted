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
use if "$]" < 5.041010, 'List::Util' => 'any';
use if "$]" >= 5.041010, experimental => 'keyword_any';

use Test::JSON::Schema::Acceptance;
use lib 't/lib';
use Helper;

my @all_versions = qw(3 4 6 7 2019 2020 9999);

# [ compatibility string, valid versions... ]
my @tests = (
  [ undef, @all_versions ],
  [ '', @all_versions ],

  [ '3', @all_versions ],
  [ '4', qw(4 6 7 2019 2020 9999) ],
  [ '6', qw(6 7 2019 2020 9999) ],
  [ '7', qw(7 2019 2020 9999) ],
  [ '2019', qw(2019 2020 9999) ],
  [ '2020', qw(2020 9999) ],
  [ '9999', '9999' ],

  [ '<=3', '3' ],
  [ '<=4', qw(3 4) ],
  [ '<=7', qw(3 4 6 7) ],
  [ '<=2019', qw(3 4 6 7 2019) ],
  [ '<=2020', qw(3 4 6 7 2019 2020) ],

  [ '3,<=2019', qw(3 4 6 7 2019) ],
  [ '3,<=4', qw(3 4) ],
  [ '3,<=7', qw(3 4 6 7) ],
  [ '4,<=2019', qw(4 6 7 2019) ],
  [ '4,<=7', qw(4 6 7) ],
  [ '6,<=2019', qw(6 7 2019) ],
  [ '6,<=7', qw(6 7) ],
  [ '7,<=2019',qw(7 2019) ],
  [ '7,<=2020', qw(7 2019 2020) ],
  [ '2019,<=2020', qw(2019 2020) ],

  [ '=3', '3' ],
  [ '=4', '4' ],
  [ '=7', '7' ],
  [ '=2019', '2019' ],
  [ '=2020', '2020' ],

  [ '=3,7,<=2020', qw(3 7 2019 2020) ],
  [ '<=3,7', qw(3 7 2019 2020 9999) ],
  [ '=3,7', qw(3 7 2019 2020 9999) ]
);

# convert short versions used in tests to the long version used by the acceptance() sub
my %long_versions = (
  3 => 'draft3',
  4 => 'draft4',
  6 => 'draft6',
  7 => 'draft7',
  2019 => 'draft2019-09',
  2020 => 'draft2020-12',
  9999 => 'proposal',
);

foreach my $test (@tests) {
  my ($compatibility_string, @compatible) = @$test;
  my $class = 'Test::JSON::Schema::Acceptance';

  foreach my $version (qw(3 4 6 7 2019 2020 9999)) {
    if (any { $_ eq $version } @compatible) {
      ok($class->compatible($long_versions{$version}, $compatibility_string), 'version "'.$version.'" is compatible with compatibility string '
        .(defined $compatibility_string ? '"'.$compatibility_string.'"' : '<undef>'));
    }
    else {
      ok(!$class->compatible($long_versions{$version}, $compatibility_string), 'version "'.$version.'" is not compatible with compatibility string '
        .(defined $compatibility_string ? '"'.$compatibility_string.'"' : '<undef>'));
    }
  }
}

done_testing;
