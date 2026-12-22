#!/usr/bin/perl -w

# Deterministic arithmetic tests for Number::WithError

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

sub check_result {
    my ($res, $exp_num, $o1, $o2, $err_calc, $unstable, $label, $flip1, $flip2) = @_;
    ok( defined($res), "$label: defined" ) or return;
    isa_ok( $res, 'Number::WithError', $label );
    ok( numeq($res->{num}, $exp_num, $unstable), "$label: numeric value ($res->{num} vs $exp_num)" );

    my $n_e1 = scalar @{$o1->{errors}};
    my $n_e2 = scalar @{$o2->{errors}};
    my $exp_len = $n_e1 > $n_e2 ? $n_e1 : $n_e2;
    is( scalar(@{$res->{errors}}), $exp_len, "$label: error count" ) or return;

    for my $i (0 .. $exp_len - 1) {
        my $e1   = $o1->{errors}[$i];
        my $e2   = $o2->{errors}[$i];
        my $eres = $res->{errors}[$i];

        if (ref($e1) eq 'ARRAY' || ref($e2) eq 'ARRAY') {
            is( ref($eres), 'ARRAY', "$label: err[$i] is arrayref" ) or next;
            for my $side (0, 1) {
                my $v1 = ref($e1) eq 'ARRAY' ? ($e1->[$flip1 ? 1 - $side : $side] || 0) : ($e1 || 0);
                my $v2 = ref($e2) eq 'ARRAY' ? ($e2->[$flip2 ? 1 - $side : $side] || 0) : ($e2 || 0);
                my $exp_e = $err_calc->($v1, $v2, $o1->{num}, $o2->{num});
                ok( numeq($eres->[$side] || 0, $exp_e, $unstable), "$label: err[$i][$side]" );
            }
        }
        else {
            isnt( ref($eres), 'ARRAY', "$label: err[$i] is not arrayref" );
            my $exp_e = $err_calc->($e1 || 0, $e2 || 0, $o1->{num}, $o2->{num});
            ok( numeq($eres || 0, $exp_e, $unstable), "$label: err[$i]" );
        }
    }
}

my $err_add = sub { sqrt($_[0]**2 + $_[1]**2) };
my $err_sub = sub { sqrt($_[0]**2 + $_[1]**2) };
my $err_mul = sub { sqrt(($_[0]*$_[3])**2 + ($_[2]*$_[1])**2) };
my $err_div = sub { sqrt(($_[0]/$_[3])**2 + ($_[2]*$_[1]/($_[3]**2))**2) };
my $err_pow = sub { sqrt(($_[3]*$_[2]**($_[3]-1)*$_[0])**2 + (log($_[2])*$_[2]**$_[3]*$_[1])**2) };

# 1. Exact analytical tests for all 5 operators (method + overload + reversed scalar)
{
    my $a = witherror(3, 4);
    my $b = witherror(5, 3);
    check_result($a->add($b), 8, $a, $b, $err_add, 0, 'exact add()');
    check_result($a + $b,     8, $a, $b, $err_add, 0, 'exact +');
    check_result($a + 5,      8, $a, witherror(5), $err_add, 0, 'exact + scalar');
    check_result(5 + $a,      8, witherror(5), $a, $err_add, 0, 'exact scalar +');
    is( $a->{num}, 3, 'add does not mutate lhs' );
}

{
    my $a = witherror(10, 4);
    my $b = witherror(3, 3);
    check_result($a->subtract($b), 7,  $a, $b, $err_sub, 0, 'exact subtract()');
    check_result($a - $b,          7,  $a, $b, $err_sub, 0, 'exact -');
    check_result($a - 3,           7,  $a, witherror(3), $err_sub, 0, 'exact - scalar');
    check_result(3 - $a,          -7,  witherror(3), $a, $err_sub, 0, 'exact scalar -');
    is( $a->{num}, 10, 'subtract does not mutate lhs' );
}

{
    my $a = witherror(10, 1);
    my $b = witherror(2, 0.5);
    check_result($a->multiply($b), 20, $a, $b, $err_mul, 0, 'exact multiply()');
    check_result($a * $b,          20, $a, $b, $err_mul, 0, 'exact *');
    check_result($a * 2,           20, $a, witherror(2), $err_mul, 0, 'exact * scalar');
    check_result(2 * $a,           20, witherror(2), $a, $err_mul, 0, 'exact scalar *');
}

{
    my $a = witherror(10, 1);
    my $b = witherror(2, 0.5);
    check_result($a->divide($b), 5,   $a, $b, $err_div, 0, 'exact divide()');
    check_result($a / $b,        5,   $a, $b, $err_div, 0, 'exact /');
    check_result($a / 2,         5,   $a, witherror(2), $err_div, 0, 'exact / scalar');
    check_result(20 / $b,        10,  witherror(20), $b, $err_div, 0, 'exact scalar /');
}

{
    my $a = witherror(2, 0.1);
    my $b = witherror(3, 0.2);
    check_result($a->exponentiate($b), 8, $a, $b, $err_pow, 1, 'exact exponentiate()');
    check_result($a ** $b,             8, $a, $b, $err_pow, 1, 'exact **');
    check_result($a ** 3,              8, $a, witherror(3), $err_pow, 1, 'exact ** scalar');
    check_result(2 ** $b,              8, witherror(2), $b, $err_pow, 1, 'exact scalar **');
}

# 2. Compound assignment (+=, -=, *=, /=, **=), ++, --, unary -
{
    my $x = witherror(10, 3);
    $x += witherror(5, 4);
    ok( numeq($x->{num}, 15, 0), '+= num' );
    ok( numeq($x->{errors}[0], 5, 0), '+= err' );

    $x -= witherror(5, 12);
    ok( numeq($x->{num}, 10, 0), '-= num' );
    ok( numeq($x->{errors}[0], 13, 0), '-= err' );

    my $y = witherror(4, 0.2);
    $y *= 3;
    ok( numeq($y->{num}, 12, 0), '*= scalar num' );
    ok( numeq($y->{errors}[0], 0.6, 0), '*= scalar err' );

    $y /= 2;
    ok( numeq($y->{num}, 6, 0), '/= scalar num' );
    ok( numeq($y->{errors}[0], 0.3, 0), '/= scalar err' );

    my $z = witherror(2, 0.1);
    $z **= 3;
    ok( numeq($z->{num}, 8, 1), '**= scalar num' );
    ok( numeq($z->{errors}[0], 1.2, 1), '**= scalar err' );

    my $inc = witherror(5, 0.5);
    $inc++;
    ok( numeq($inc->{num}, 6, 0), '++ num' );
    ok( numeq($inc->{errors}[0], 0.5, 0), '++ preserves err' );
    $inc--;
    ok( numeq($inc->{num}, 5, 0), '-- num' );
    ok( numeq($inc->{errors}[0], 0.5, 0), '-- preserves err' );

    my $neg = -$inc;
    ok( numeq($neg->{num}, -5, 0), 'unary - num' );
    ok( numeq($neg->{errors}[0], 0.5, 0), 'unary - err' );
}

# 3. Error shape combinations (0 errors, unequal counts, asym+sym, sym+asym, asym+asym, [e], undef)
{
    my $no_err1 = witherror(7);
    my $no_err2 = witherror(3);
    check_result($no_err1 + $no_err2, 10, $no_err1, $no_err2, $err_add, 0, '0 errors + 0 errors');

    my $sym_multi = witherror(4, 0.1, [0.2, 0.4], undef, [0.3]);
    my $asym      = witherror(2, [0.3, 0.5], 0.1);
    check_result($sym_multi + $asym, 6, $sym_multi, $asym, $err_add, 0, 'mixed shapes l1 > l2 (+)');
    check_result($asym + $sym_multi, 6, $asym, $sym_multi, $err_add, 0, 'mixed shapes l1 < l2 (+)');
    check_result($sym_multi * $asym, 8, $sym_multi, $asym, $err_mul, 0, 'mixed shapes l1 > l2 (*)');
    check_result($asym / $sym_multi, 0.5, $asym, $sym_multi, $err_div, 0, 'mixed shapes l1 < l2 (/)', 0, 1);
}

# 4. Negative base in exponentiation: exact integer with zero exp error works, fractional returns undef
{
    my $neg = witherror(-2, 0.1);
    my $pos = witherror(3, 0.1);
    ok( !defined($neg->exponentiate($pos)), 'negative base ** nonzero-err exponent -> undef' );
    ok( !defined($neg ** $pos),            'overload negative base ** nonzero-err exponent -> undef' );
    ok( !defined((-2) ** $pos),            'negative scalar ** nonzero-err exponent -> undef' );
    ok( !defined($neg ** 2.5),             'negative base ** fractional exponent -> undef' );

    my $sq = $neg ** 2;
    isa_ok($sq, 'Number::WithError', '(-2 +/- 0.1) ** 2');
    ok( numeq($sq->{num}, 4, 0), '(-2) ** 2 == 4' );
    ok( numeq($sq->{errors}[0], 0.4, 0), '(-2 +/- 0.1) ** 2 err == 0.4' );

    my $cu = $neg ** 3;
    isa_ok($cu, 'Number::WithError', '(-2 +/- 0.1) ** 3');
    ok( numeq($cu->{num}, -8, 0), '(-2) ** 3 == -8' );
    ok( numeq($cu->{errors}[0], 1.2, 0), '(-2 +/- 0.1) ** 3 err == 1.2' );
}

# 5. Migrated regression cases from former t/regression.txt
{
    my $r1_x = witherror(
        '0.194832607460787', ['-0.00314829576770226'], ['-0.00338321369511579', '-0.00302312953471399'],
        ['0.00636695234011923', '0.000224660381975007'], ['-0.00531895108095309', '-0.00101094818901605'],
        '0.00585056919273767', '0.0136735030367351', ['-0.00997085163359731'],
        ['0.0118753374857742', '-0.00869971775375807'], undef, '0.0141310583185451',
        ['-0.00342104964381414', '-0.00850508237910831'], ['0.00707614199751521', '-0.0129388311336094'],
        ['-0.00235795653079397', '-0.00332152096277443'], ['0.00949857414334954'],
        ['-0.00572200814076456', '-0.0094479981168927'], '0.0288259255060792', undef
    );
    my $r1_y = witherror(
        '-0.609920500981799', '0.0489830068611806', ['0.00563537801594321', '-0.00630364348036786'],
        '0.0483544669476573', undef, undef, '-0.0038825622857473', undef, '0.0500534538612598',
        ['-0.0096893252956592', '0.00653855893759481'], ['-0.00247966823026819', '0.00632154201501248'],
        undef, ['-0.00337017792260966', '-0.00179727112891242'], '-0.0256475721380599'
    );
    check_result($r1_x + $r1_y, $r1_x->{num} + $r1_y->{num}, $r1_x, $r1_y, $err_add, 0, 'regression: overload +');

    my $r2_x = witherror(
        '-0.742878726573048', '-0.0672514612332593', ['0.00411931570670099', '-0.00174563984656517'],
        ['-0.04291134927298', '0.00798111747289454']
    );
    my $r2_y = witherror(
        '-0.248092203842416', '-0.0215762293562687', ['0.0110948047792331', '-0.0137645421794326'],
        '-0.0197287784751041', '0.0117409424940313', ['-0.0200085523620278', '0.00653965313222778'],
        ['0.00760513054404299', '-0.0140473325600357'], ['0.0131350811828497', '0.00921773941203992'],
        '0.0314432152646509', ['0.0188579877297113', '0.00596949497983745'], ['-0.0282914897564577'],
        ['-0.00281160955709596', '-0.000960088756406741']
    );
    check_result($r2_x->add($r2_y), $r2_x->{num} + $r2_y->{num}, $r2_x, $r2_y, $err_add, 0, 'regression: add() method');

    my $r3_x = witherror(
        '0.18289999220047', '0.0475119391100094', '0.000700260171414155', ['0.00279501491913479'],
        '-0.039862981273243', '-0.00815938783310344', '0.0494601107502525',
        ['-0.000635945142260633', '0.00808189361328561'], '-0.00859886889816117',
        ['0.0204061616414327'], ['0.0126182476884297', '-0.00200491060566842'],
        undef, '-0.0308791443249984', ['0.0160728160016725', '-0.00887381325089104'],
        ['-0.00651942153156095', '-0.0127302472452055']
    );
    my $r3_y = '0.524131256979537';
    check_result($r3_y + $r3_x, $r3_y + $r3_x->{num}, witherror($r3_y), $r3_x, $err_add, 0, 'regression: scalar + obj');
}

# 6. Deterministic seeded randomized sweep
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

sub gen_obj {
    my ($min, $max, $max_errs) = @_;
    my $val = $min + rand($max - $min);
    $val = 1.5 if abs($val) < 0.05;
    return witherror($val, gen_errors($max_errs));
}

for my $trial (1 .. 30) {
    my $o1 = gen_obj(-50, 50, 6);
    my $o2 = gen_obj(-50, 50, 6);
    my $s  = -25 + rand(50);
    $s = 1.25 if abs($s) < 0.05;

    check_result($o1->add($o2),      $o1->{num} + $o2->{num}, $o1, $o2, $err_add, 0, "rand[$trial] add()");
    check_result($o1 + $o2,          $o1->{num} + $o2->{num}, $o1, $o2, $err_add, 0, "rand[$trial] +");
    check_result($s + $o1,           $s + $o1->{num}, witherror($s), $o1, $err_add, 0, "rand[$trial] scalar +");

    check_result($o1->subtract($o2), $o1->{num} - $o2->{num}, $o1, $o2, $err_sub, 0, "rand[$trial] subtract()", 0, 1);
    check_result($o1 - $o2,          $o1->{num} - $o2->{num}, $o1, $o2, $err_sub, 0, "rand[$trial] -", 0, 1);
    check_result($s - $o1,           $s - $o1->{num}, witherror($s), $o1, $err_sub, 0, "rand[$trial] scalar -", 0, 1);

    check_result($o1->multiply($o2), $o1->{num} * $o2->{num}, $o1, $o2, $err_mul, 0, "rand[$trial] multiply()", $o2->{num} < 0, $o1->{num} < 0);
    check_result($o1 * $o2,          $o1->{num} * $o2->{num}, $o1, $o2, $err_mul, 0, "rand[$trial] *", $o2->{num} < 0, $o1->{num} < 0);
    check_result($s * $o1,           $s * $o1->{num}, witherror($s), $o1, $err_mul, 0, "rand[$trial] scalar *", $o1->{num} < 0, $s < 0);

    check_result($o1->divide($o2),   $o1->{num} / $o2->{num}, $o1, $o2, $err_div, 0, "rand[$trial] divide()", $o2->{num} < 0, $o1->{num} > 0);
    check_result($o1 / $o2,          $o1->{num} / $o2->{num}, $o1, $o2, $err_div, 0, "rand[$trial] /", $o2->{num} < 0, $o1->{num} > 0);
    check_result($s / $o1,           $s / $o1->{num}, witherror($s), $o1, $err_div, 0, "rand[$trial] scalar /", $o1->{num} < 0, $s > 0);

    my $p1 = gen_obj(0.2, 10, 5);
    my $p2 = gen_obj(0.1, 4,  5);
    my $ps = 0.2 + rand(4);
    check_result($p1->exponentiate($p2), $p1->{num} ** $p2->{num}, $p1, $p2, $err_pow, 1, "rand[$trial] exponentiate()", $p2->{num} < 0, $p1->{num} < 1);
    check_result($p1 ** $p2,             $p1->{num} ** $p2->{num}, $p1, $p2, $err_pow, 1, "rand[$trial] **", $p2->{num} < 0, $p1->{num} < 1);
    check_result($ps ** $p1,             $ps ** $p1->{num}, witherror($ps), $p1, $err_pow, 1, "rand[$trial] scalar **", $p1->{num} < 0, $ps < 1);
}

# 7. Math::BigFloat (witherror_big) arithmetic
{
    my $b1 = witherror_big('10', '0.3');
    my $b2 = witherror_big('2',  '0.4');

    my $sum = $b1 + $b2;
    isa_ok($sum->{num}, 'Math::BigFloat', 'big + num');
    ok( numeq($sum->{num}, 12, 0), 'big + value' );
    ok( numeq($sum->{errors}[0], 0.5, 0), 'big + err' );

    my $diff = $b1 - $b2;
    isa_ok($diff->{num}, 'Math::BigFloat', 'big - num');
    ok( numeq($diff->{num}, 8, 0), 'big - value' );
    ok( numeq($diff->{errors}[0], 0.5, 0), 'big - err' );

    my $prod = $b1 * $b2;
    isa_ok($prod->{num}, 'Math::BigFloat', 'big * num');
    ok( numeq($prod->{num}, 20, 0), 'big * value' );
    ok( numeq($prod->{errors}[0], sqrt(0.6**2 + 4**2), 0), 'big * err' );

    my $quot = $b1 / $b2;
    isa_ok($quot->{num}, 'Math::BigFloat', 'big / num');
    ok( numeq($quot->{num}, 5, 0), 'big / value' );
    ok( numeq($quot->{errors}[0], sqrt(0.15**2 + 1**2), 0), 'big / err' );

    my $pow = $b2 ** witherror_big('3', '0.1');
    isa_ok($pow->{num}, 'Math::BigFloat', 'big ** num');
    ok( numeq($pow->{num}, 8, 1), 'big ** value' );
    my $exp_pow_e = sqrt((12*0.4)**2 + (log(2)*8*0.1)**2);
    ok( numeq($pow->{errors}[0], $exp_pow_e, 1), 'big ** err' );

    my $ba1 = witherror_big('10', ['0.2', '0.4'], '0.1');
    my $ba2 = witherror_big('5',  '0.3', ['0.2', '0.5']);
    my $bsum = $ba1 + $ba2;
    isa_ok($bsum->{num}, 'Math::BigFloat', 'big asym+multi num');
    is( scalar(@{$bsum->{errors}}), 2, 'big asym+multi error count' );
    ok( numeq($bsum->{errors}[0][0], sqrt(0.2**2 + 0.3**2), 0), 'big asym+multi err[0][0]' );
    ok( numeq($bsum->{errors}[0][1], sqrt(0.4**2 + 0.3**2), 0), 'big asym+multi err[0][1]' );
    ok( numeq($bsum->{errors}[1][0], sqrt(0.1**2 + 0.2**2), 0), 'big asym+multi err[1][0]' );
    ok( numeq($bsum->{errors}[1][1], sqrt(0.1**2 + 0.5**2), 0), 'big asym+multi err[1][1]' );
}

# 8. Identity, negative operands, and chained expressions
{
    my $a = witherror(4, 0.3);
    my $b = witherror(2, 0.4);
    my $c = witherror(3, 0.1);
    my $d = witherror(6, 0.2);
    my $e = witherror(2, 0.1);

    check_result(0 + $a,  4, witherror(0), $a, $err_add, 0, 'identity 0 + a');
    check_result(1 * $a,  4, witherror(1), $a, $err_mul, 0, 'identity 1 * a');
    check_result($a / 1,  4, $a, witherror(1), $err_div, 0, 'identity a / 1');
    check_result($a ** 1, 4, $a, witherror(1), $err_pow, 1, 'identity a ** 1');
    check_result($a ** 0, 1, $a, witherror(0), $err_pow, 1, 'identity a ** 0');

    my $neg1 = witherror(-4, 0.2);
    my $neg2 = witherror(-2, 0.1);
    check_result($neg1 * $neg2, 8, $neg1, $neg2, $err_mul, 0, 'neg * neg');
    check_result($neg1 / $neg2, 2, $neg1, $neg2, $err_div, 0, 'neg / neg');

    my $chain = ($a + $b) * $c - $d / $e;
    isa_ok($chain, 'Number::WithError', 'chained expression');
    ok( numeq($chain->{num}, (4 + 2) * 3 - 6 / 2, 0), 'chained expression value' );
    my $exp_err = sqrt( ((0.3**2 + 0.4**2)*3**2 + (6*0.1)**2) + ((0.2/2)**2 + (6*0.1/4)**2) );
    ok( numeq($chain->{errors}[0], $exp_err, 0), 'chained expression error' );
}

# 9. Regression: method calls with scalar/constructor args and invalid operands
{
    my $x = witherror(10, 3);
    check_result($x->add(2),             12, $x, witherror(2),       $err_add, 0, 'method add(scalar)');
    check_result($x->subtract(2),         8, $x, witherror(2),       $err_sub, 0, 'method subtract(scalar)');
    check_result($x->multiply(3),        30, $x, witherror(3),       $err_mul, 0, 'method multiply(scalar)');
    check_result($x->divide(2),           5, $x, witherror(2),       $err_div, 0, 'method divide(scalar)');
    check_result($x->exponentiate(2),   100, $x, witherror(2),       $err_pow, 1, 'method exponentiate(scalar)');
    check_result($x->add('2 +/- 4'),     12, $x, witherror(2, 4),    $err_add, 0, 'method add(string)');
    check_result($x->add(2, 4),          12, $x, witherror(2, 4),    $err_add, 0, 'method add(num, err)');

    ok( !defined($x->add('invalid')),      'method add(invalid) -> undef' );
    ok( !defined($x + 'invalid'),          'overload + invalid -> undef' );
    ok( !defined('invalid' - $x),          'overload invalid - obj -> undef' );
    ok( !defined($x * 'invalid'),          'overload * invalid -> undef' );
    ok( !defined($x / 'invalid'),          'overload / invalid -> undef' );
    ok( !defined($x ** 'invalid'),         'overload ** invalid -> undef' );
}

# 10. Regression: zero-base exponentiation edge cases
{
    my $z_err  = witherror(0, 0.1);
    my $z_zero = witherror(0, 0);
    my $e_pos  = witherror(2, 0.1);

    my $z2 = $z_err ** 2;
    isa_ok($z2, 'Number::WithError', '0(+/-0.1) ** 2');
    is( $z2->{num}, 0, '0 ** 2 value is 0' );
    is( $z2->{errors}[0], 0, '0(+/-0.1) ** 2 error is 0' );

    my $z1 = $z_err ** 1;
    isa_ok($z1, 'Number::WithError', '0(+/-0.1) ** 1');
    is( $z1->{num}, 0, '0 ** 1 value is 0' );
    is( $z1->{errors}[0], 0.1, '0(+/-0.1) ** 1 error is 0.1' );

    ok( !defined($z_err ** $e_pos), '0 ** (2 +/- 0.1) -> undef' );
    ok( !defined($z_err ** 0.5),    '0(+/-0.1) ** 0.5 -> undef' );
    ok( !defined($z_zero ** -1),    '0 ** -1 -> undef' );

    my $zz = $z_zero ** 0.5;
    isa_ok($zz, 'Number::WithError', '0(+/-0) ** 0.5');
    is( $zz->{num}, 0, '0 ** 0.5 value is 0' );
}

# 11. Sign-aware asymmetric error propagation and overflow/underflow-safe quadrature
{
    my $a = witherror(10, [2, 1]);
    my $neg_a = -$a;
    is( $neg_a->{num}, -10, '-(10 +2 -1) value' );
    is_deeply( $neg_a->{errors}[0], [1, 2], '-(10 +2 -1) swaps asymmetric bounds to +1 -2' );

    my $b = witherror(5, [3, 0.5]);
    my $diff = $a - $b;
    is( $diff->{num}, 5, '(10 +2 -1) - (5 +3 -0.5) value' );
    ok( numeq($diff->{errors}[0][0], sqrt(2**2 + 0.5**2), 0), 'diff upper uses a_upper and b_lower' );
    ok( numeq($diff->{errors}[0][1], sqrt(1**2 + 3**2),   0), 'diff lower uses a_lower and b_upper' );

    my $huge1 = witherror(1e200, 3e199);
    my $huge2 = witherror(1e200, 4e199);
    my $hsum  = $huge1 + $huge2;
    ok( numeq($hsum->{errors}[0] / 1e199, 5, 0), 'hypot prevents overflow at 1e200' );

    my $tiny1 = witherror(1e-200, 3e-201);
    my $tiny2 = witherror(1e-200, 4e-201);
    my $tsum  = $tiny1 + $tiny2;
    ok( numeq($tsum->{errors}[0] / 1e-201, 5, 0), 'hypot prevents underflow at 1e-200' );

    my $hdiv = witherror(2e200, 1e199) / witherror(1e200, 1e199);
    ok( numeq($hdiv->{num}, 2, 0), 'division by 1e200 value' );
    ok( numeq($hdiv->{errors}[0], sqrt(0.1**2 + 0.2**2), 0), 'division by 1e200 avoids n2^2 overflow' );

    # Mixed Math::BigFloat + scalar, and division by zero
    my $bmix = witherror_big('10', '0.3') + 2;
    isa_ok($bmix->{num}, 'Math::BigFloat', 'big + scalar preserves BigFloat num');
    isa_ok($bmix->{errors}[0], 'Math::BigFloat', 'big + scalar preserves BigFloat err');
    ok( numeq($bmix->{num}, 12, 0), 'big + scalar value' );

    my $bmix_m = witherror_big('10', '0.3')->add(2);
    isa_ok($bmix_m->{num}, 'Math::BigFloat', 'big->add(scalar) preserves BigFloat num');
    isa_ok($bmix_m->{errors}[0], 'Math::BigFloat', 'big->add(scalar) preserves BigFloat err');

    ok( !defined(witherror(5, 0.1) / 0), 'division by 0 returns undef' );
    ok( !defined(witherror(1, 0.1) / witherror(0, 0.1)), 'division by 0+/-0.1 returns undef' );
}

done_testing();
