use strict;
use warnings;
use Test::More tests => 7;
use lib qw(t);
use TestModule;

my $calendar = TestModule->new();
my @warnings;
local $SIG{__WARN__} = sub { push @warnings, @_ };

is( $calendar->is_holiday(), 0, 'missing date still returns false' );
like(
    shift @warnings,
    qr/is_holiday called without a date/,
    'diagnostic identifies the missing date'
);
is_deeply( $calendar->holidays(), {}, 'missing year returns an empty hash' );
like(
    shift @warnings,
    qr/holidays called without a year/,
    'diagnostic identifies the missing year'
);

my $days = $calendar->holidays( year => 2025 );
$days->{1231} = 'Local entry';
is_deeply( $calendar->holidays(2026), {}, 'each result is independent' );
$calendar->is_holiday( 2026, 1, 1 );
is_deeply( \@warnings, [], 'ordinary calls are quiet' );

{
    no warnings 'Date::Holidays::Super';
    $calendar->is_holiday();
    $calendar->holidays();
}
is_deeply( \@warnings, [], 'callers can disable the fallback warnings' );
