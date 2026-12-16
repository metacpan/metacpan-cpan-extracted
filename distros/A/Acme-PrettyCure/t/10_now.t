use v5.44;
use utf8;
use Test2::V0;
use lib 't/lib';
use Test::PrettyCure;

use Acme::PrettyCure;

use Time::Piece ();

# `now` is the girls of the last series in the data that has started by today. The very last one may
# not have yet: a new series is added in January, before its first day (author/periodic-update.md).
my $today  = Time::Piece::localtime()->ymd;
my @now    = map { ref } Acme::PrettyCure->now;
my ($last) = grep { $_->first_aired->ymd le $today } reverse Acme::PrettyCure->works;
my @last   = map { ref } $last->girls;

is \@now, \@last, 'now: the girls of the last series started (' . $last->name . ')';

done_testing;
