#!/usr/bin/perl -w

# Deterministic function tests for Number::WithError

use strict;
use warnings;
use File::Basename ();
use File::Spec;
use lib ();
BEGIN {
    $| = 1;
    unless ( $ENV{HARNESS_ACTIVE} ) {
        my $root = File::Spec->catdir( File::Basename::dirname(__FILE__), File::Spec->updir() );
        chdir $root or die "chdir($root): $!";
        lib->import(
            File::Spec->catdir( 'blib', 'lib' ),
            'lib',
        );
    }
}

use Test::More 0.88;
use Number::WithError qw(:all);

use constant EPS          => 1e-8;
use constant EPS_UNSTABLE => 1e-6;
use constant PI           => 4 * atan2(1, 1);

sub numeq {
    my ($got, $exp, $unstable) = @_;
    return 0 if !defined($got) || !defined($exp);
    my $diff = abs($got - $exp);
    if ($unstable) {
        my $min = abs($got) < abs($exp) ? abs($got) : abs($exp);
        return $diff < abs(EPS_UNSTABLE * $min) + EPS;
    }
    return $diff < EPS;
}

sub check_unary {
    my ($res, $exp_num, $o1, $err_calc, $unstable, $label, $flip) = @_;
    ok( defined($res), "$label: defined" ) or return;
    isa_ok( $res, 'Number::WithError', $label );
    ok( numeq($res->{num}, $exp_num, $unstable), "$label: numeric value ($res->{num} vs $exp_num)" );

    my $exp_len = scalar @{$o1->{errors}};
    is( scalar(@{$res->{errors}}), $exp_len, "$label: error count" ) or return;

    for my $i (0 .. $exp_len - 1) {
        my $e1   = $o1->{errors}[$i];
        my $eres = $res->{errors}[$i];
        if (ref($e1) eq 'ARRAY') {
            is( ref($eres), 'ARRAY', "$label: err[$i] is arrayref" ) or next;
            for my $side (0, 1) {
                my $v1 = $e1->[$flip ? 1 - $side : $side] || 0;
                my $exp_e = $err_calc->($v1, $o1->{num});
                ok( numeq($eres->[$side] || 0, $exp_e, $unstable), "$label: err[$i][$side]" );
            }
        }
        else {
            isnt( ref($eres), 'ARRAY', "$label: err[$i] is not arrayref" );
            my $exp_e = $err_calc->($e1 || 0, $o1->{num});
            ok( numeq($eres || 0, $exp_e, $unstable), "$label: err[$i]" );
        }
    }
}

my $err_sqrt = sub { abs($_[0] / (2 * sqrt($_[1]))) };
my $err_log  = sub { abs($_[0] / $_[1]) };
my $err_sin  = sub { abs($_[0] * cos($_[1])) };
my $err_cos  = sub { abs($_[0] * sin($_[1])) };
my $err_tan  = sub { abs($_[0] / (cos($_[1])**2)) };
my $err_abs  = sub { $_[0] };

# 1. Exact analytical tests
{
    my $s = witherror(4, 0.4);
    check_unary($s->sqrt(), 2, $s, $err_sqrt, 0, 'exact sqrt()');
    check_unary(sqrt($s),   2, $s, $err_sqrt, 0, 'exact overload sqrt');

    my $l = witherror(exp(2), exp(2) * 0.05);
    check_unary($l->log(), 2, $l, $err_log, 1, 'exact log()');
    check_unary(log($l),   2, $l, $err_log, 1, 'exact overload log');

    my $z = witherror(0, 0.1);
    check_unary($z->sin(), 0, $z, $err_sin, 0, 'exact sin(0)');
    check_unary(sin($z),   0, $z, $err_sin, 0, 'exact overload sin(0)');
    check_unary($z->cos(), 1, $z, $err_cos, 0, 'exact cos(0)');
    check_unary(cos($z),   1, $z, $err_cos, 0, 'exact overload cos(0)');
    check_unary($z->tan(), 0, $z, $err_tan, 1, 'exact tan(0)');

    my $p2 = witherror(PI / 2, 0.1);
    check_unary($p2->sin(), 1, $p2, $err_sin, 0, 'exact sin(pi/2)');
    check_unary($p2->cos(), 0, $p2, $err_cos, 0, 'exact cos(pi/2)');

    my $p4 = witherror(PI / 4, 0.1);
    check_unary($p4->tan(), 1, $p4, $err_tan, 1, 'exact tan(pi/4)');

    my $neg = witherror(-5, 0.2);
    my $abs_res = $neg->abs();
    check_unary($abs_res, 5, $neg, $err_abs, 0, 'exact abs(-5)');
    is( $neg->{num}, -5, 'abs() does not mutate original' );
    check_unary(abs($neg), 5, $neg, $err_abs, 0, 'exact overload abs(-5)');

    my $pos = witherror(5, 0.2);
    check_unary($pos->abs(), 5, $pos, $err_abs, 0, 'exact abs(5)');
}

# 2. Domain/edge cases (negative input to sqrt/log -> undef)
{
    my $neg = witherror(-4, 0.1);
    ok( !defined($neg->sqrt()), 'sqrt() on negative returns undef' );
    ok( !defined(sqrt($neg)),   'overload sqrt on negative returns undef' );
    ok( !defined($neg->log()),  'log() on negative returns undef' );
    ok( !defined(log($neg)),    'overload log on negative returns undef' );
}

# 3. Error shapes (0 errors, symmetric, asymmetric, 1-elem array, undef, multiple)
{
    my $no_err = witherror(2.5);
    check_unary($no_err->sqrt(), sqrt(2.5), $no_err, $err_sqrt, 0, '0 errors sqrt');
    check_unary($no_err->sin(),  sin(2.5),  $no_err, $err_sin,  0, '0 errors sin');
    check_unary($no_err->cos(),  cos(2.5),  $no_err, $err_cos,  0, '0 errors cos');
    check_unary($no_err->tan(),  sin(2.5)/cos(2.5), $no_err, $err_tan, 1, '0 errors tan');
    check_unary($no_err->abs(),  2.5,       $no_err, $err_abs,  0, '0 errors abs');

    my $mixed = witherror(1.2, 0.05, [0.1, 0.2], undef, [0.03]);
    check_unary($mixed->sqrt(), sqrt(1.2), $mixed, $err_sqrt, 0, 'mixed shapes sqrt');
    check_unary($mixed->log(),  log(1.2),  $mixed, $err_log,  1, 'mixed shapes log');
    check_unary($mixed->sin(),  sin(1.2),  $mixed, $err_sin,  0, 'mixed shapes sin');
    check_unary($mixed->cos(),  cos(1.2),  $mixed, $err_cos,  0, 'mixed shapes cos', 1);
    check_unary($mixed->tan(),  sin(1.2)/cos(1.2), $mixed, $err_tan, 1, 'mixed shapes tan');
    check_unary($mixed->abs(),  1.2,       $mixed, $err_abs,  0, 'mixed shapes abs');
}

# 4. Migrated regression case from former t/regression.txt
{
    my $reg = witherror(
        '0.682823557615082', ['0.00242949829996129', '0.0182205339727761'],
        '-0.0193854227274523', '0.00281210388784055', undef,
        ['0.00921297457779182', '-0.00394290258807298'],
        ['0.00241113107586134', '4.55694772292445e-05'], '0.0119275172972764',
        ['0.0203823939972232', '0.0111481217477426'],
        ['-0.0024284520125944', '0.0172051016905473'],
        ['0.0101214808412199', '2.56522480214343e-05']
    );
    check_unary($reg->tan(), sin($reg->{num}) / cos($reg->{num}), $reg, $err_tan, 1, 'regression: tan() method');
}

# 5. Deterministic seeded randomized sweep
srand(42);

sub gen_errors {
    my ($max_n) = @_;
    my $n = int(rand($max_n + 1));
    my @errs;
    for (1 .. $n) {
        my $r = rand();
        if ($r < 0.4) {
            push @errs, (rand() - 0.5) * 0.2;
        }
        elsif ($r < 0.8) {
            push @errs, [ (rand() - 0.5) * 0.2, (rand() - 0.5) * 0.2 ];
        }
        elsif ($r < 0.9) {
            push @errs, [ (rand() - 0.5) * 0.2 ];
        }
        else {
            push @errs, undef;
        }
    }
    return @errs;
}

for my $trial (1 .. 30) {
    my $pos = witherror(0.2 + rand(20), gen_errors(6));
    my $any = witherror(-10 + rand(20), gen_errors(6));
    my $ang = witherror(-1.3 + rand(2.6), gen_errors(6)); # avoid cos == 0

    check_unary($pos->sqrt(), sqrt($pos->{num}), $pos, $err_sqrt, 0, "rand[$trial] sqrt()");
    check_unary(sqrt($pos),   sqrt($pos->{num}), $pos, $err_sqrt, 0, "rand[$trial] overload sqrt");

    check_unary($pos->log(),  log($pos->{num}),  $pos, $err_log,  1, "rand[$trial] log()");
    check_unary(log($pos),    log($pos->{num}),  $pos, $err_log,  1, "rand[$trial] overload log");

    check_unary($any->sin(),  sin($any->{num}),  $any, $err_sin,  0, "rand[$trial] sin()", cos($any->{num}) < 0);
    check_unary(sin($any),    sin($any->{num}),  $any, $err_sin,  0, "rand[$trial] overload sin", cos($any->{num}) < 0);

    check_unary($any->cos(),  cos($any->{num}),  $any, $err_cos,  0, "rand[$trial] cos()", sin($any->{num}) > 0);
    check_unary(cos($any),    cos($any->{num}),  $any, $err_cos,  0, "rand[$trial] overload cos", sin($any->{num}) > 0);

    check_unary($ang->tan(),  sin($ang->{num}) / cos($ang->{num}), $ang, $err_tan, 1, "rand[$trial] tan()");

    check_unary($any->abs(),  abs($any->{num}),  $any, $err_abs,  0, "rand[$trial] abs()", $any->{num} < 0);
    check_unary(abs($any),    abs($any->{num}),  $any, $err_abs,  0, "rand[$trial] overload abs", $any->{num} < 0);
}

# 6. Math::BigFloat (witherror_big) functions
{
    my $b = witherror_big('4', '0.4');
    my $bs = $b->sqrt();
    isa_ok($bs->{num}, 'Math::BigFloat', 'big sqrt num');
    ok( numeq($bs->{num}, 2, 0), 'big sqrt value' );
    ok( numeq($bs->{errors}[0], 0.1, 0), 'big sqrt err' );

    my $bl = witherror_big('2', '0.2')->log();
    isa_ok($bl->{num}, 'Math::BigFloat', 'big log num');
    ok( numeq($bl->{num}, log(2), 1), 'big log value' );
    ok( numeq($bl->{errors}[0], 0.1, 1), 'big log err' );

    my $bt = witherror_big('0.5', '0.05');
    check_unary($bt->sin(), sin(0.5), $bt, $err_sin, 0, 'big sin()');
    check_unary($bt->cos(), cos(0.5), $bt, $err_cos, 0, 'big cos()');
    check_unary($bt->tan(), sin(0.5)/cos(0.5), $bt, $err_tan, 1, 'big tan()');

    my $bn = witherror_big('-3.5', '0.25');
    my $ba = $bn->abs();
    isa_ok($ba->{num}, 'Math::BigFloat', 'big abs num');
    ok( numeq($ba->{num}, 3.5, 0), 'big abs value' );
    ok( numeq($ba->{errors}[0], 0.25, 0), 'big abs err' );

    my $bm = witherror_big('1.2', ['0.05', '0.1'], '0.02');
    check_unary($bm->sin(), sin(1.2), $bm, $err_sin, 0, 'big asym+multi sin()');
    check_unary($bm->cos(), cos(1.2), $bm, $err_cos, 0, 'big asym+multi cos()', 1);
}

# 7. Chained function expressions
{
    my $x = witherror(0.5, 0.02);
    my $s = sin($x);
    my $c = cos($x);
    my $sum_sq = $s * $s + $c * $c;
    isa_ok($sum_sq, 'Number::WithError', 'sin^2 + cos^2');
    ok( numeq($sum_sq->{num}, 1, 0), 'sin^2 + cos^2 == 1' );
}

# 8. Regression: domain / division-by-zero edge cases at 0
{
    my $z0  = witherror(0);
    my $z00 = witherror(0, 0);
    my $ze  = witherror(0, 0.1);

    ok( !defined($z0->log()),  'log(0) -> undef' );
    ok( !defined(log($ze)),    'overload log(0 +/- 0.1) -> undef' );

    my $s0 = $z0->sqrt();
    isa_ok($s0, 'Number::WithError', 'sqrt(0) with no errors');
    is( $s0->{num}, 0, 'sqrt(0) value is 0' );

    my $s00 = $z00->sqrt();
    isa_ok($s00, 'Number::WithError', 'sqrt(0 +/- 0)');
    is( $s00->{num}, 0, 'sqrt(0 +/- 0) value is 0' );
    is( $s00->{errors}[0], 0, 'sqrt(0 +/- 0) error is 0' );

    ok( !defined($ze->sqrt()), 'sqrt(0 +/- 0.1) -> undef' );
    ok( !defined(sqrt($ze)),   'overload sqrt(0 +/- 0.1) -> undef' );
}

# 9. Sign-aware asymmetric error propagation in unary functions
{
    my $neg_abs = witherror(-5, [0.2, 0.1])->abs();
    is( $neg_abs->{num}, 5, 'abs(-5 +0.2 -0.1) value' );
    is_deeply( $neg_abs->{errors}[0], [0.1, 0.2], 'abs(-5 +0.2 -0.1) swaps bounds to +0.1 -0.2' );

    my $cos_dec = witherror(PI / 2, [0.2, 0.1])->cos();
    ok( numeq($cos_dec->{errors}[0][0], 0.1, 0), 'cos(pi/2) upper bound uses lower input error' );
    ok( numeq($cos_dec->{errors}[0][1], 0.2, 0), 'cos(pi/2) lower bound uses upper input error' );
}

done_testing();
