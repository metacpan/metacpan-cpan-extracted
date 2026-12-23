#!/usr/bin/perl

use strict;
use warnings;
use 5.010;
use utf8;

use Config;
use Math::BigInt;
use POSIX ();
use Test::Most;

use_ok('Data::Formula') or die;

my $this_file = __FILE__;

SIMPLE_FORMULA: {
    my $formula = 'n212 - n213 + n314 + n354';
    note('testing formula: ' . $formula);
    my $df = Data::Formula->new(
        variables => [qw( n212 n213 n314 n354 )],
        formula   => $formula,
    );
    my $tokens = $df->_tokens;
    eq_or_diff($tokens, [qw( n212 - n213 + n314 + n354)], '_tokens()');

    my $used_variables = $df->used_variables;
    eq_or_diff($used_variables, [qw( n212 n213 n314 n354 )], 'used_variables()');

    my $rpn = $df->_rpn;
    eq_or_diff(
        $rpn,
        [   'n212', 'n213',
            {'name' => '-', calc => 'minus', method => 'minus', prio => 10,}, 'n314',
            {'name' => '+', calc => 'plus',  method => 'plus',  prio => 10,}, 'n354',
            {'name' => '+', calc => 'plus',  method => 'plus',  prio => 10,},
        ],
        '_rpn()'
    );

    my $val = $df->calculate(
        n212 => 5,
        n213 => 10,
        n314 => 7,
        n354 => 100
    );
    is($val, (5 - 10 + 7 + 100), 'calculate()');
}

SIMPLE_FORMULA2: {
    my $formula = 'n212 - (n213 + n314 + n354)';
    note('testing formula: ' . $formula);
    my $df = Data::Formula->new(formula => $formula,);

    my $val = $df->calculate(
        n212 => 5,
        n213 => 2,
        n314 => 3,
        n354 => 6,
    );
    is($val, (5 - (2 + 3 + 6)), 'calculate()');

    my $rpn = $df->_rpn;
    eq_or_diff(
        $rpn,
        [   'n212',
            'n213',
            'n314',
            {'name' => '+', calc => 'plus', method => 'plus', prio => 110,},
            'n354',
            {'name' => '+', calc => 'plus',  method => 'plus',  prio => 110,},
            {'name' => '-', calc => 'minus', method => 'minus', prio => 10,},
        ],
        '_rpn()'
    );
}

MULTIPLICATION_FORMULA: {
    my $formula = 'n212 - n213 * n314 + n354';
    note('testing formula: ' . $formula);
    my $df = Data::Formula->new(formula => $formula,);

    my $val = $df->calculate(
        n212 => 5,
        n213 => 10,
        n314 => 7,
        n354 => 100
    );
    is($val, (5 - (10 * 7) + 100), 'calculate()');

    my $tokens = $df->_tokens;
    eq_or_diff($tokens, [qw( n212 - n213 * n314 + n354)], '_tokens()');

    my $rpn = $df->_rpn;
    eq_or_diff(
        $rpn,
        [   'n212',
            'n213',
            'n314',
            {'name' => '*', calc => 'multiply', method => 'multiply', prio => 50,},
            {'name' => '-', calc => 'minus',    method => 'minus',    prio => 10,},
            'n354',
            {'name' => '+', calc => 'plus', method => 'plus', prio => 10,},
        ],
        '_rpn()'
    );
}

LONGER_FORMULA: {
    my $formula = 'n212 - n213 + n314 * (n354 + n394) - 10';
    note('testing formula: ' . $formula);
    my $df = Data::Formula->new(
        variables => [qw( n212 n213 n274 n294 n314 n334 n354 n374 n394 )],
        formula   => $formula,
    );
    my $tokens = $df->_tokens;
    eq_or_diff($tokens, [qw( n212 - n213 + n314 * ( n354 + n394 ) - 10 )], '_tokens()');

    my $used_variables = $df->used_variables;
    eq_or_diff($used_variables, [qw( n212 n213 n314 n354 n394 )], 'used_variables()');

    my $rpn = $df->_rpn;
    eq_or_diff(
        $rpn,
        [   'n212',
            'n213',
            {'name' => '-', calc => 'minus', method => 'minus', prio => 10,},
            'n314',
            'n354',
            'n394',
            {'name' => '+', calc => 'plus',     method => 'plus',     prio => 110,},
            {'name' => '*', calc => 'multiply', method => 'multiply', prio => 50,},
            {'name' => '+', calc => 'plus',     method => 'plus',     prio => 10,},
            10,
            {'name' => '-', calc => 'minus', method => 'minus', prio => 10,},
        ],
        '_rpn()'
    );

    my $val = $df->calculate(
        n212 => 5,
        n213 => 10,
        n314 => 2,
        n354 => 3,
        n394 => 9,
    );
    is($val, (5 - 10 + (2 * (3 + 9)) - 10), 'calculate()');
}

DIVISION_FORMULA: {
    my $formula = 'n45 / n100';
    note('testing formula: ' . $formula);
    my $df = Data::Formula->new(formula => $formula,);

    my $val = $df->calculate(
        n100 => 100,
        n45  => 45,
    );
    is($val, (45 / 100), 'calculate()');

    my $tokens = $df->_tokens;
    eq_or_diff($tokens, [qw( n45 / n100 )], '_tokens()');

    my $rpn = $df->_rpn;
    eq_or_diff($rpn,
        ['n45', 'n100', {'name' => '/', calc => 'divide', method => 'divide', prio => 50,},],
        '_rpn()');
}

DIVISION_BY_ZERO_FORMULA: {
    my $formula = 'n100 / ( n10 - n10 )';
    note('testing formula: ' . $formula);
    my $df = Data::Formula->new(
        formula  => $formula,
        on_error => 0,
    );

    my $val = $df->calculate(
        n100 => 100,
        n10  => 10,
    );
    is($val, 0, 'calculate()');
}

DIVISION_BY_ZERO_FORMULA_EXCEPTION: {
    my $formula = 'n100 / ( n10 - n10 )';
    note('testing formula: ' . $formula);
    my $df = Data::Formula->new(formula => $formula,);

    throws_ok(
        sub {
            my $val = $df->calculate(
                n100 => 100,
                n10  => 10,
            );
        },
        qr/division by zero.+$this_file/,
        'calculate() -> division by zero'
    );
}

DIVISION_BY_ZERO_FORMULA_CODE: {
    my $formula = 'n100 / ( n10 - n10 )';
    note('testing formula: ' . $formula);
    my $df = Data::Formula->new(
        formula  => $formula,
        on_error => sub {$_[0]},
    );

    my $val = $df->calculate(
        n100 => 100,
        n10  => 10,
    );
    is($val, 'Illegal division by zero', 'calculate() -> code ref result');
}

DIVISION_BY_UNDEF_FORMULA: {
    my $formula = 'n100 / nope ';
    note('testing formula: ' . $formula);
    my $df = Data::Formula->new(
        formula  => $formula,
        on_error => 0,
    );

    my $val = $df->calculate(n100 => 100,);
    is($val, 0, 'calculate()');
}

DIVISION_BY_UNDEF_FORMULA_EXCEPTION: {
    my $formula = 'n100 / nope ';
    note('testing formula: ' . $formula);
    my $df = Data::Formula->new(formula => $formula,);

    throws_ok(
        sub {
            my $val = $df->calculate(n100 => 100,);
        },
        qr/"nope" is not a literal number, not a valid token.+$this_file/,
        'calculate() throws for an unknown token'
    );
}

PERCENT_FORMULA: {
    my $formula = '100 * n45 / n100 ';
    note('testing formula: ' . $formula);
    my $df = Data::Formula->new(formula => $formula,);

    my $val = $df->calculate(
        n100 => 100,
        n45  => 45,
    );
    is($val, 45, 'calculate()');
}

subtest 'Missing and undefined variable values' => sub {
    my $df = Data::Formula->new(formula => 'a + b', on_missing_token => 7);
    is($df->calculate(a => 2), 9, 'Uses the configured scalar for an omitted variable');
    is($df->calculate(a => 2, b => undef), 2, 'An explicitly undefined value still counts as zero');

    $df->on_missing_token(0);
    is($df->calculate(a => 2), 2, 'Uses a zero fallback');

    my @missing;
    $df->on_missing_token(sub { push(@missing, @_); return 5; });
    is($df->calculate(a => 3), 8, 'Uses the callback result for another row');
    is_deeply(\@missing, ['b'], 'Passes the omitted variable name to the callback');
};

subtest 'An error ends the evaluation' => sub {
    my @errors;
    my $df = Data::Formula->new(
        formula  => '8 + (1 / divisor) + later',
        on_error => sub { push(@errors, @_); return 99; },
        on_missing_token => sub { die 'unexpected lookup after the error'; },
    );
    is($df->calculate(divisor => 0), 99, 'Returns the error handler result directly');
    is_deeply(\@errors, ['Illegal division by zero'], 'Calls the error handler once');
    is($df->calculate(divisor => 1, later => 2), 11, 'Reuses the parsed formula after an error');

    $df = Data::Formula->new(formula => 'missing + 2', on_error => undef);
    is($df->calculate(), undef, 'Returns an undefined fallback for an omitted variable');
};

subtest 'Binary formula syntax' => sub {
    for my $formula ('', '1 + 2)', '(1)(2)', '1 2+3', '()', '1+', '+1', 'a*/1', '-') {
        my $df = Data::Formula->new(formula => $formula);
        throws_ok(sub { $df->calculate(a => 2) }, qr/^Invalid formula:/, "Rejects '$formula'");
    }

    my $invalid = Data::Formula->new(formula => '(1 + 2', on_error => 'invalid');
    is($invalid->calculate(), 'invalid', 'Handles a syntax error through on_error');
    $invalid->clear_on_error;
    throws_ok(sub { $invalid->calculate() }, qr/^Invalid formula:/, 'A retry still rejects the invalid formula');

    my $valid = Data::Formula->new(formula => " ( a + (b * 2) ) - (b + 1) ");
    is($valid->calculate(a => 4, b => 3), 6, 'Evaluates nested groups separated by whitespace');
};

subtest 'Unary minus' => sub {
    for my $case (
        ['-a+b', 2],
        ['a*-1', -3],
        ['a-(-b)', 8],
        ['-(a+b)', -8],
        ['--a', 3],
        ['2 * -(3 + 4) + 1', -13],
        ['8/-2/-2', 2],
    ) {
        my ($formula, $expected) = @$case;
        my $df = Data::Formula->new(formula => $formula, on_error => sub { $_[0] });
        is($df->calculate(a => 3, b => 5), $expected, "Evaluates '$formula'");
    }
};

subtest 'Numeric literals and variable discovery' => sub {
    my $df = Data::Formula->new(formula => 'a*1.5 + .5 + 2. + a');
    is_deeply($df->used_variables, [qw(a a)], 'Reports variables in order and excludes decimals');
    is($df->calculate(a => 2), 7.5, 'Evaluates the same decimal literals');

    $df = Data::Formula->new(formula => '. + 2');
    throws_ok(sub { $df->calculate() }, qr/is not a literal number/, 'Requires at least one digit in a literal');

    $df = Data::Formula->new(formula => '18446744073709551616', on_error => 'unknown');
    is($df->calculate(), 0 + '18446744073709551616', 'Classifies an integer before numeric conversion');

    $df = Data::Formula->new(formula => '1 + 1.5');
    is($df->calculate(1 => 8, '1.5' => 9), 2.5, 'Variable bindings cannot override numeric literals');
};

subtest 'Syntax checks do not evaluate the formula' => sub {
    my $on_missing = sub { die 'unexpected evaluation during syntax check' };
    my $valid = Data::Formula->new(formula => 'a / 0', on_missing_token => $on_missing);
    my $syntax_error;
    lives_ok { $syntax_error = $valid->syntax_error } 'Checks syntax without evaluation'
        or return;
    is($syntax_error, undef, 'Accepts valid syntax with a missing operand value and zero divisor');

    my $invalid = Data::Formula->new(
        formula => '(a+',
        on_error => sub { die 'unexpected handler call during syntax check' },
        on_missing_token => $on_missing,
    );
    my $message = $invalid->syntax_error;
    is($message, q{Invalid formula: unmatched '('}, 'Returns the syntax error without calling on_error');
    $invalid->on_error(sub { $_[0] });
    is($invalid->calculate(), $message, 'Uses the same diagnostic for evaluation');
    is_deeply($invalid->used_variables, ['a'], 'Still lists variable tokens from invalid syntax');
};

subtest 'Arithmetic options' => sub {
    throws_ok { Data::Formula->new(formula => 'a', arithmetic => 'invalid') }
        qr/arithmetic/, 'Rejects unknown arithmetic modes at construction';
    throws_ok { Data::Formula->new(formula => 'a', arithmetic => 'binary64') }
        qr/max_abs/, 'Explicit binary64 mode requires a limit';
};

sub supports_test_binary64 {
    return unless $Config{nvtype} eq 'double' && $Config{nvsize} == 8
        && POSIX->can('fegetround') && POSIX->can('isfinite')
        && POSIX->can('fma') && POSIX->can('signbit');
    return eval {
        my $smallest = unpack('d>', pack('H*', '0000000000000001'));
        my $half_ulp = 1 / 9007199254740992;
        my ($one, $three, $a, $b) = map { unpack('d>', pack('d>', $_)) }
            (1, 3, 5262695964514146, 6686905332390333);
        POSIX::fegetround() == POSIX::FE_TONEAREST()
            && POSIX::isfinite(POSIX::fma($smallest, 2, 0))
            && POSIX::signbit(-1)
            && POSIX::fma($smallest, 2, 0) > $smallest
            && POSIX::fma(1, $half_ulp, 1) == 1
            && POSIX::fma(-1, $half_ulp, -1) == -1
            && POSIX::fma(3, $half_ulp, 1) == 1 + 4 * $half_ulp
            && unpack('H*', pack('d>', $a / $b)) eq '3fe92f3a724a0705'
            && unpack('H*', pack('d>', $one / $three)) eq '3fd5555555555555'
            && unpack('H*', pack('d>', -$one / $three)) eq 'bfd5555555555555';
    };
}

subtest 'Checked binary64 arithmetic' => sub {
    plan skip_all => 'Requires a supported binary64 runtime' unless supports_test_binary64();

    my $max = 9007199254740991;
    my $df;
    lives_ok { $df = Data::Formula->new(formula => '(a+1)-1', max_abs => $max) }
        'Constructs a checked formula' or return;
    throws_ok { $df->calculate(a => $max) } qr/exceeds max_abs/,
        'Rejects an intermediate even if the final result would fit';
    cmp_ok($df->calculate(a => $max - 1), '==', $max - 1,
        'Reuses the formula with an exact in-range integer result');

    for my $case (
        ['a * a + later', {a => 4294967296}, qr/exceeds max_abs/],
        ['-a', {a => $max + 1}, qr/exceeds max_abs/],
        ['9007199254740992', {}, qr/exceeds max_abs/],
        ['a', {a => 'Inf'}, qr/not finite/],
        ['a', {a => 'NaN'}, qr/not finite/],
        ['a', {a => 'abc'}, qr/not numeric/],
    ) {
        my ($formula, $values, $error) = @$case;
        my $checked = Data::Formula->new(
            formula => $formula, max_abs => $max,
            on_error => sub { $_[0] },
            on_missing_token => sub { die 'unexpected lookup after a range error' },
        );
        like($checked->calculate(%$values), $error, "Rejects invalid numeric input or result for '$formula'");
    }

    for my $case (
        ['1/2', {}, 0.5],
        ['a+b', {a => '1e3', b => undef}, 1000],
        ['(1 + 1 / 2 / 4503599627370496) - 1', {}, 0],
        ['(1 + 1 / 9007199254740991) - 1', {}, 2**-52],
        ['(a+1)-a', {a => 9007199254740992}, 0],
    ) {
        my ($formula, $values, $expected) = @$case;
        my $checked = Data::Formula->new(
            formula => $formula, arithmetic => 'binary64', max_abs => '18446744073709551616',
        );
        is($checked->calculate(%$values), $expected, "Rounds binary64 operations in '$formula'");
    }

    my $smallest = unpack('d>', pack('H*', '0000000000000001'));
    my $subnormal = Data::Formula->new(formula => 'a / 2', max_abs => 2);
    is($subnormal->calculate(a => $smallest * 2), $smallest, 'Preserves a subnormal result');
    is($subnormal->calculate(a => $smallest), 0, 'Rounds an underflow midpoint to zero');

    for my $formula (qw(-0+-0 -0-0 0*-2 0/-2)) {
        my $checked = Data::Formula->new(formula => $formula, max_abs => 2);
        is(unpack('H*', pack('d>', $checked->calculate())), '8000000000000000',
            "Preserves the negative zero from '$formula'");
    }

    my $overflow = Data::Formula->new(formula => 'a*a', max_abs => '1e300', on_error => sub { $_[0] });
    like($overflow->calculate(a => '1e200'), qr/Result is not finite/,
        'Rejects an infinite result even with finite in-range operands');

    for my $limit (undef, 0, -1, 'Inf', 'NaN', 'abc') {
        throws_ok { Data::Formula->new(formula => 'a', max_abs => $limit, on_error => undef) }
            qr/max_abs/, 'Invalid limits are constructor errors';
    }
};

subtest 'Checked binary64 verifies the rounding mode' => sub {
    plan skip_all => 'Requires a supported binary64 runtime and POSIX rounding control'
        unless supports_test_binary64() && POSIX->can('fesetround');
    my $original = POSIX::fegetround();
    plan skip_all => 'Cannot set upward rounding'
        unless eval { POSIX::fesetround(POSIX::FE_UPWARD()) == 0 };
    POSIX::fesetround($original) == 0 or die 'Cannot restore test process rounding mode';

    my $midpoint = '1.00000000000000011102230246251565404236316680908203125';
    my $df;
    lives_ok { $df = Data::Formula->new(formula => 'a', max_abs => $midpoint, on_error => sub { $_[0] }) }
        'Constructs under round-to-nearest' or return;
    POSIX::fesetround(POSIX::FE_UPWARD()) == 0 or die 'Cannot set test process rounding mode';
    eval { Data::Formula->new(formula => 'a', max_abs => $midpoint) };
    my $constructor_error = $@;
    my $evaluation_error = eval { $df->calculate(a => 1) };
    POSIX::fesetround($original) == 0 or die 'Cannot restore test process rounding mode';
    like($constructor_error, qr/round-to-nearest/, 'Rejects upward rounding before converting the bound');
    like($evaluation_error, qr/round-to-nearest/, 'Routes a later rounding change through on_error');
    is($df->calculate(a => 1), 1, 'Accepts the inclusive limit after restoring nearest rounding');
    like($df->calculate(a => 1 + 2**-52), qr/exceeds max_abs/, 'The bound did not round up');

    $df->on_missing_token(sub { POSIX::fesetround(POSIX::FE_UPWARD()); return 1 });
    my $callback_error = eval { $df->calculate() };
    POSIX::fesetround($original) == 0 or die 'Cannot restore test process rounding mode';
    like($callback_error, qr/round-to-nearest/, 'Checks rounding after a missing-value callback');
};

subtest 'Checked binary64 rejects incompatible operation results' => sub {
    plan skip_all => 'Requires a supported binary64 runtime' unless supports_test_binary64();
    my $df = Data::Formula->new(formula => 'a+b', max_abs => 2, on_error => sub { $_[0] });
    {
        my $fma = POSIX->can('fma');
        no warnings 'redefine';
        local *POSIX::fma = sub {
            # Simulate upward rounding even though fegetround still reports nearest.
            return 1 + 2**-52 if $_[0] == 1 && $_[1] == 2**-53 && $_[2] == 1;
            return $fma->(@_);
        };
        like($df->calculate(a => 1, b => 2**-53), qr/round-to-nearest/,
            'Rejects an arithmetic midpoint that rounded upward');
    }
    for my $case (
        [5262695964514146, 6686905332390333, '3fe92f3a724a0704', 'rounds twice'],
        [1, 3, '3fd5555555555556', 'rounds upward'],
        [-1, 3, 'bfd5555555555556', 'rounds downward'],
    ) {
        my ($a, $b, $wrong_bits, $problem) = @$case;
        my $divide = Data::Formula->can('_rpn_calc_divide');
        no warnings 'redefine';
        local *Data::Formula::_rpn_calc_divide = sub {
            my ($self, $stack) = @_;
            if ($stack->[-2] == $a && $stack->[-1] == $b) {
                @$stack = (unpack('d>', pack('H*', $wrong_bits)));
                return $stack;
            }
            return $divide->(@_);
        };
        throws_ok { Data::Formula->new(formula => 'a/b', max_abs => 2) }
            qr/binary64 division/, "Rejects a runtime whose division $problem";
    }
};

subtest 'Exact BigInt arithmetic' => sub {
    my $large = '18446744073709551617';
    my $df;
    lives_ok {
        $df = Data::Formula->new(formula => "a+$large", arithmetic => 'bigint');
    } 'Constructs a BigInt formula' or return;
    my $result = $df->calculate(a => $large);
    isa_ok($result, 'Math::BigInt');
    is("$result", '36893488147419103234', 'Preserves all digits of a variable and a literal');

    my $exact = Data::Formula->new(formula => '-(a*2)/2', arithmetic => 'bigint');
    is('' . $exact->calculate(a => $large), "-$large", 'Keeps large intermediates and signed exact division');

    my $division = Data::Formula->new(
        formula => 'a / b', arithmetic => 'bigint', on_error => sub { $_[0] },
    );
    like($division->calculate(a => -3, b => 2), qr/exact division/, 'Rejects a nonzero remainder');
    like($division->calculate(a => 2, b => undef), qr/division by zero/, 'Treats undef as zero and rejects a zero divisor');
    like($division->calculate(a => '1.5', b => 1), qr/decimal integer/, 'Rejects fractional inputs');
    like($division->calculate(a => Math::BigInt->binf(), b => 1), qr/decimal integer/, 'Rejects non-finite BigInt objects');
    is('' . $division->calculate(a => -12, b => 3), '-4', 'Reuses the formula after errors');

    my $bounded = Data::Formula->new(
        formula => '(a+1)-1', arithmetic => 'bigint', max_abs => $large, on_error => sub { $_[0] },
    );
    like($bounded->calculate(a => $large), qr/exceeds max_abs/, 'Checks the exact limit on an intermediate');
    is('' . $bounded->calculate(a => '18446744073709551616'), '18446744073709551616',
        'Allows a result exactly at the limit before a later operation');
    throws_ok { Data::Formula->new(formula => 'a', arithmetic => 'bigint', max_abs => '1.5') }
        qr/max_abs/, 'Rejects a fractional BigInt limit at construction';
};

subtest 'BigInt uses exact settings and preserves caller state' => sub {
    my $input = Math::BigInt->new(1230);
    $input->accuracy(3);
    my @observed;
    local $Math::BigInt::accuracy = 2;
    local $Math::BigInt::upgrade = 'Math::BigFloat';

    my $df;
    lives_ok {
        $df = Data::Formula->new(
            formula => '(a + missing) / divisor', arithmetic => 'bigint',
            on_missing_token => sub { push(@observed, Math::BigInt->accuracy); return 1 },
            on_error => sub { push(@observed, Math::BigInt->accuracy); return $_[0] },
        );
    } 'Constructs BigInt mode with ambient rounding settings' or return;
    is('' . $df->calculate(a => $input, divisor => 1), '1231', 'Uses the stored digits without rounding metadata');
    like($df->calculate(a => $input, divisor => 2), qr/exact division/, 'Does not promote inexact division');
    is("$input", '1230', 'Preserves the input object');
    is($input->accuracy, 3, 'Preserves the input object accuracy');
    is_deeply(\@observed, [2, 2, 2], 'Both callbacks see the caller settings');
};

throws_ok(
    sub { Data::Formula->new() },
    qr/(?:formula.*required|required.*formula)/i,
    'Requires a formula at construction',
);

done_testing();
