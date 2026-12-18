use strict;
use warnings;
use Test::More;

use Date::Easter;

my @functions = qw(gregorian_easter orthodox_easter julian_easter easter);

# Years that are not whole numbers from 1 up are errors, not guesses.
my @bad = ( 0, -1, -2000, 1999.5, 'x', 'MCMXCIX', '', ' ', ' 2000', '2000 ', "2000\n",
    '1e3', '0x7d0', '2,000', '--5', '2000.0', '+-5', 'Inf', 'NaN' );

for my $function (@functions) {
    my $code = Date::Easter->can($function);
    for my $year (@bad) {
        my $shown = $year;
        $shown =~ s/\n/\\n/g;
        eval { $code->($year) };
        like( $@, qr/^Year must be a positive whole number, not '\Q$year\E' at /,
            "$function('$shown') croaks" );
    }
    eval { $code->() };
    like( $@, qr/^Year is required at /, "$function() with no year croaks" );
    eval { $code->(undef) };
    like( $@, qr/^Year is required at /, "$function(undef) croaks" );
    eval { $code->(1_000_000_001) };
    like( $@, qr/^Year 1000000001 is too large \(the limit is 1000000000\) at /,
        "$function(1000000001) croaks" );
    eval { $code->( 10**12 ) };
    like( $@, qr/is too large/, "$function(10**12) croaks" );
}

# Errors point at the caller, not at the module.
eval { gregorian_easter('bad') };
like( $@, qr/ at \Q$0\E line \d+/, 'the error names the caller\'s file and line' );

# Numeric strings are fine, and so is a plus sign. The caller's variable
# is left alone.
my $year = '2026';
is_deeply( [ gregorian_easter($year) ], [ 4, 5 ], 'a string year works' );
is( $year, '2026', 'and the caller\'s variable is not changed' );
is_deeply( [ gregorian_easter('+2026') ], [ 4, 5 ], 'a leading plus is allowed' );
is_deeply( [ gregorian_easter('02026') ], [ 4, 5 ], 'leading zeros are allowed' );
is_deeply( [ gregorian_easter(2026.0) ], [ 4, 5 ], '2026.0 is the number 2026' );

# The limits themselves.
for my $function (@functions) {
    my $code = Date::Easter->can($function);
    my @first = eval { $code->(1) };
    is( scalar @first, 2, "$function(1) works" );
}
my @last = eval { gregorian_easter(1_000_000_000) };
is( scalar @last, 2, 'gregorian_easter(1_000_000_000) works' );
@last = eval { julian_easter(1_000_000_000) };
is( scalar @last, 2, 'julian_easter(1_000_000_000) works' );

# Before 1583 there was no Gregorian calendar, so these dates are what the
# calendar would have said if it had existed (a "proleptic" date).
is_deeply( [ gregorian_easter(1500) ], [ 4, 1 ], 'proleptic Gregorian Easter, 1500' );
is_deeply( [ orthodox_easter(1500) ], [ 4, 29 ], 'orthodox Easter, 1500, in Gregorian terms' );
is_deeply( [ julian_easter(1500) ],   [ 4, 19 ],  'julian Easter, 1500' );
is_deeply( [ julian_easter(325) ],    [ 4, 18 ],  'julian Easter at the Council of Nicaea year, 325' );

done_testing();
