use strict;
use warnings;
use Test::More;

# GH#184: a 32-bit perl's Time::Local croaks for a year outside 1901..2038.
# The shim reproduces that on any host; Date::Parse then imports the wrapped subs.
BEGIN {
    require Time::Local;
    no strict 'refs';
    no warnings 'redefine';
    for my $name (qw(timegm timelocal)) {
        my $orig = \&{"Time::Local::$name"};
        *{"Time::Local::$name"} = sub {
            my $y = $_[5] < 1000 ? $_[5] + 1900 : $_[5];
            Carp::croak("Cannot handle date (@_)") if $y < 1901 || $y > 2038;
            goto &$orig;
        };
    }
}

use Date::Parse qw(str2time strptime);
use Date::Language;

my $lang = Date::Language->new('English');

for my $input ('1000-W01-1', '1000W011', '2100-W01-1T00:00:00Z',
               '1000-01-01', '2100-01-01T00:00:00Z', '1000-001') {
    my ($t, @list, $lt);
    ok(eval { $t = str2time($input); 1 }, "str2time('$input') does not die")
        or diag $@;
    ok(eval { @list = strptime($input); 1 }, "strptime('$input') does not die")
        or diag $@;
    ok(eval { $lt = $lang->str2time($input); 1 },
       "Date::Language->str2time('$input') does not die") or diag $@;
    is($t,  undef, "str2time('$input') returns undef");
    is($lt, undef, "Date::Language->str2time('$input') returns undef");
}

for my $input ('1000-W01-1', '2100-W01-1') {
    my @list = eval { strptime($input) };
    is(scalar @list, 0, "strptime('$input') returns an empty list");
    @list = eval { $lang->strptime($input) };
    is(scalar @list, 0, "Date::Language->strptime('$input') returns an empty list");
}

is(str2time('2025-W17-1T00:00:00Z'), 1745193600, 'an in-range week date still parses');
is(str2time('2025-04-21T00:00:00Z'), 1745193600, 'an in-range calendar date still parses');

done_testing;
