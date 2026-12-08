use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

# Today is after the last series in the data (the data is updated a few times a year, after the
# series start), so `now` is its girls.
my @now    = map { ref } Acme::PrettyCure->now;
my ($last) = reverse Acme::PrettyCure->works;
my @last   = map { ref } $last->girls;

is \@now, \@last, 'now: the girls of the last series in the data (' . $last->name . ')';

done_testing;
