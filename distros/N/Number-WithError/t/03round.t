#!/usr/bin/perl -w

use strict;
use lib ();
use File::Spec::Functions ':ALL';
BEGIN {
	$| = 1;
	unless ( $ENV{HARNESS_ACTIVE} ) {
		require FindBin;
		$FindBin::Bin = $FindBin::Bin; # Avoid a warning
		chdir catdir( $FindBin::Bin, updir() );
		lib->import(
			catdir('blib', 'lib'),
			'lib',
			);
	}
}

use Test::More 0.88;


#####################################################################

use Number::WithError qw/:all/;

my @n = (
	# input, sig digit, output before 'e', output exponent
	[ 6555070.45039773, -2, "6.55507045", 6 ],
	[ 65795926.2302157, 5,  "6.58", 7 ],
	[ 0.19100942843788, -3, "1.91", -1 ],
	[ 1234.19100942843788, -3, "1.234191", 3 ],
	[ 1234.19100942843788, 0, "1.234", 3 ],
	[ 1.234942843788, 0, "1", 0 ],
	[ 1.234942843788, 3, "0", 3 ],
	[ 0.0005234942843788, -1, "0", -1 ],
	[ 0.0005234942843788, -3, "1", -3 ],
	[ 523.4942843788, 3, "1", 3 ],
	[ 523.4942843788, 2, "5", 2 ],
	
	[ -6555070.45039773, -2, "-6.55507045", 6 ],
	[ -65795926.2302157, 5,  "-6.58", 7 ],
	[ -0.19100942843788, -3, "-1.91", -1 ],
	[ -1234.19100942843788, -3, "-1.234191", 3 ],
	[ -1234.19100942843788, 0, "-1.234", 3 ],
	[ -1.234942843788, 0, "-1", 0 ],
	[ -1.234942843788, 3, "0", 3 ],
	[ -0.0005234942843788, -1, "0", -1 ],
	[ -0.0005234942843788, -3, "-1", -3 ],
	[ -523.4942843788, 3, "-1", 3 ],
	[ -523.4942843788, 2, "-5", 2 ],
);

foreach my $n (@n) {
	my $num = Number::WithError->new($n->[0],"1e".($n->[1]+1))->number();
	ok($num =~ /^([+-]?(?:\d+|\d*\.\d+))[eE]([+-]?\d+)$/, "Number '$n->[0]' is rounded to the correct format (result: $num)");
	my $f = $1;
	my $s = $2;
	ok($f eq $n->[2]);
	ok($s == $n->[3]);
}


foreach my $n (@n) {
	my $num = Number::WithError->new_big($n->[0],"1e".($n->[1]+1))->number();
	ok($num =~ /^([+-]?(?:\d+|\d*\.\d+))[eE]([+-]?\d+)$/, "Number '$n->[0]' is rounded to the correct format (result: $num)");
	my $f = $1;
	my $s = $2;
	ok($f eq $n->[2]);
	ok($s == $n->[3]);
}

# Edge cases: round(), error(), very large/small exponents, negative zero, zero-error numbers
{
    my $no_err = Number::WithError->new(42);
    is( $no_err->round(), '42', 'round() with no errors' );
    is_deeply( $no_err->error(), [], 'error() with no errors' );

    my $neg_zero = Number::WithError->new(-0.0001, 0.1);
    is( $neg_zero->number(), '0e-2', 'small negative rounded to 0 at -2' );

    my $big_exp = Number::WithError->new(1.2346e20, 0.01e20);
    is( $big_exp->number(), '1.235e+20', 'large exponent 1e20 rounding' );
    is( $big_exp->round(),  '1.235e+20 +/- 1.0e+18', 'large exponent 1e20 round()' );

    my $small_exp = Number::WithError->new(1.2346e-20, 0.01e-20);
    is( $small_exp->number(), '1.235e-20', 'small exponent 1e-20 rounding' );
    is( $small_exp->round(),  '1.235e-20 +/- 1.0e-22', 'small exponent 1e-20 round()' );

    my $asym = Number::WithError->new(1.2345, [0.02, 0.03]);
    is_deeply( $asym->error(), [['2.0e-02', '3.0e-02']], 'error() formats asymmetric errors' );

    # Regression: carry-over digit loss, Inf, BigFloat full precision & huge exponents
    is( Number::WithError::round_a_number(9.999, -2), '1.000e+01', '9.999 carry-over preserves sig digit' );
    is( Number::WithError::round_a_number('Inf', -2), 'Inf',       'round_a_number Inf' );

    my $hi = Number::WithError->new_big('1.2345678901234567890123456789', '1e-25');
    is( $hi->number(), '1.23456789012345678901234568e+00', 'BigFloat preserves full precision on number()' );

    my $huge = Number::WithError->new_big('1.2346e500', '1e498');
    is( $huge->number(), '1.235e+500', 'BigFloat handles exponents > 1e308' );

    is( Number::WithError::round_a_number(1.2346e105, 102),  '1.235e+105', '3-digit positive exponent preserved' );
    is( Number::WithError::round_a_number(1.2346e-105, -108), '1.235e-105', '3-digit negative exponent preserved' );

    # PDG 3-5-4 rounding mode
    is( Number::WithError->new(1.234, 0.354)->significant_digit('pdg'), -2, 'PDG 0.354 -> 2 sig digits (-2)' );
    is( Number::WithError->new(1.234, 0.355)->significant_digit('pdg'), -1, 'PDG 0.355 -> 1 sig digit (-1)' );
    is( Number::WithError->new(1.234, 0.949)->significant_digit('pdg'), -1, 'PDG 0.949 -> 1 sig digit (-1)' );
    is( Number::WithError->new(1.234, 0.950)->significant_digit('pdg'), -1, 'PDG 0.950 -> -1' );

    {
        local $Number::WithError::ROUNDING_MODE = 'pdg';
        is( Number::WithError->new(1.234, 0.354)->round(), '1.23e+00 +/- 3.5e-01', 'PDG 0.354 round()' );
        is( Number::WithError->new(1.234, 0.355)->round(), '1.2e+00 +/- 4e-01',   'PDG 0.355 round()' );
        is( Number::WithError->new(1.234, 0.960)->round(), '1.2e+00 +/- 1.0e+00', 'PDG 0.960 rounds to 1.0e+00' );
        is( Number::WithError->new_big('1.234', '0.355')->round(), '1.2e+00 +/- 4e-01', 'PDG BigFloat round()' );
    }

    # Per-call rounding mode without mutating $ROUNDING_MODE
    my $pm = Number::WithError->new(1.234, 0.355);
    is( $pm->round('pdg'),  '1.2e+00 +/- 4e-01', 'per-call round("pdg")' );
    is( $pm->number('pdg'), '1.2e+00',           'per-call number("pdg")' );
    is_deeply( $pm->error('pdg'), ['4e-01'],     'per-call error("pdg")' );
    is( "$pm", '1.23e+00 +/- 3.5e-01',           'overloaded "" remains default mode' );

    # Shared-exponent rendering
    is( Number::WithError->new(5.647, 0.31)->round_shared_exponent(),
        '5.65 +/- 0.31', 'round_shared_exponent at exp 0' );
    is( Number::WithError->new('0.00032678', ['2.5e-5', '3e-5'], 5e-6)->round_shared_exponent(),
        '(3.268 + 0.250 - 0.300 +/- 0.050)e-04', 'round_shared_exponent negative exp + asym' );
    is( Number::WithError->new(1234.6, 12)->round_shared_exponent(),
        '(1.235 +/- 0.012)e+03', 'round_shared_exponent positive exp' );
    is( Number::WithError->new(42)->round_shared_exponent(),
        '42', 'round_shared_exponent with no errors' );
    is( Number::WithError->new(0, 0.31)->round_shared_exponent(),
        '(0.0 +/- 3.1)e-01', 'round_shared_exponent zero value with error' );
    is( $pm->round_shared_exponent('pdg'),
        '1.2 +/- 0.4', 'round_shared_exponent("pdg")' );
    is( Number::WithError->new_big('1.2346e500', '1e498')->round_shared_exponent(),
        '(1.235 +/- 0.010)e+500', 'round_shared_exponent BigFloat huge exp' );
}

done_testing();
