use strict;
use warnings;
use Test::More;
use Time::ToHash qw(format_datetime format_datetime_cached);

subtest 'output keys' => sub {
    my $res = format_datetime("2023-10-25 14:30:05", "UTC", "en_US");
    is_deeply(
        [ sort keys %$res ],
        [ sort qw(year month day hour minute second dow_iso doy epoch date time
                  time_hm datetime iso8601_basic rfc5545 date_name weekday_long
                  weekday_short month_long month_short rfc822 rfc3339) ],
        'documented keys, nothing else'
    );
    is($res->{datetime}, "2023-10-25 14:30:05", "datetime value");
    is($res->{rfc822}, "Wed, 25 Oct 2023 14:30:05 +0000", "rfc822 value");
};

subtest 'cached variant' => sub {
    my @args = (0, "UTC", "de_DE");
    my $first = format_datetime_cached(@args);
    is($first->{year}, 1970, 'result');
    $first->{year} = 1;
    is(format_datetime_cached(@args)->{year}, 1970, 'caller cannot poison the cache');
    is(format_datetime_cached(@args, 'x_')->{x_year}, 1970, 'prefix is honoured');
    ok(!defined format_datetime_cached('nonsense'), 'invalid input');
    ok(!defined format_datetime_cached(undef), 'undef input');
    is(format_datetime_cached(0)->{year}, 1970, 'defaults');
};

done_testing();
