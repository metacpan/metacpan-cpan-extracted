use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest;
use PerCUDA;
use PerCUDA::Math ();
use POSIX         ();
use Math::BigFloat;
use Math::BigInt;

my $KERNEL = <<'K';
my $x = thread_index();
my $v = $in->[$x];
my $w = $in2->[$x];
$out->[$x][0] = exp($v / 4);
$out->[$x][1] = log($v);
$out->[$x][2] = sin($v);
$out->[$x][3] = cos($v);
$out->[$x][4] = atan2($w, $v);
$out->[$x][5] = $v ** $w;
$out->[$x][6] = floor($v) + ceil($v) * 1000;
$out->[$x][7] = sqrt($v);
$out->[$x][8] = abs($v) ** 2.5 + 2 ** $w;
K
my @NAMES = qw(exp log sin cos atan2 pow floor/ceil sqrt pow2);

srand 7;
my @in = (0, -0.0, 1, -1, 0.5, 2, 3.14159265, -2.718, 88, -103, 1e-30, 1e30, 9**9**9, -9**9**9);

# subnormals of both precisions, nan, arguments too large for a naive range
# reduction, and the edges of pow's exponent
push @in,
    (
    2**-149,           -(2**-149),              2**-140,   2**-126,
    2**-1074,          2**-1060,                2**-1022,  0.75 * 2**-1022,
    9**9**9 - 9**9**9, 1e5,                     -1e5,      1e8 + 0.5,
    2**31,             -(2**31),                2**40 + 1, 1e15,
    -1e15,             6.283185307179586 * 1e6, 2**53 - 1, 0.9999999,
    1.0000001,         2**-24,                  710,       -745,
    88.7,              -87.3,                   3.5,       -3.5,
    1e-8,
    );
push @in, map { (rand(2) - 1) * (10**(rand(8) - 3)) } 1 .. 2000;
my @in2 = map { (rand(2) - 1) * 4 } @in;
$in2[$_] = int $in2[$_] for grep { $_ % 5 == 0 } 0 .. $#in2;    # integer exponents for negative bases
{
    # exponents at the edges: 0, +-1, huge, the largest odd integer, half integers, nan, inf
    my @edge = (
        0, 1, -1, 0.5, -0.5, 2, -2, 3, -3, 1024, -1024,
        2**24 + 1,
        2**53 - 1,
        1e30, 9**9**9, -9**9**9, 9**9**9 - 9**9**9,
        0.5,  1e-30
    );
    $in2[$_] = $edge[ $_ % @edge ] for 0 .. 43;    # every special base meets an edge exponent
    $in2[ $_ + 44 ] = $edge[$_] for 0 .. $#edge;
}

my sub run ($engine, $mode, $type) {
    my $r = PerCUDA->new(
        engine   => $engine,
        mode     => $mode,
        size     => 'in',
        argument => [ in => $type, in2 => $type, out => $type ],
        returns  => ['out'],
        source   => $KERNEL,
        $type eq 'd' ? (precision => 'double') : (),
    );
    return $r->run([@in], [@in2], [ map { [ (0) x 9 ] } @in ]);
}

my sub same ($p, $g) { return "$p" eq "$g" || $p == $g }

my sub ulps ($p, $g, $type) {
    return 0       if same($p, $g);
    return 9**9**9 if $p != $p || $g != $g || abs($p) == 9**9**9 || abs($g) == 9**9**9;
    my $scale = abs($p) > abs($g) ? abs($p) : abs($g);
    my $ulp   = $scale * ($type eq 'f' ? 2**-23 : 2**-52);
    my $min   = $type eq 'f' ? 2**-149 : 2**-1074;
    return abs($p - $g) / ($ulp > $min ? $ulp : $min);
}

for my $type (qw(f d)) {
    subtest "perl engine without errors ($type)" => sub {
        for my $mode (qw(fast compat exact)) {
            my $out = run('perl', $mode, $type);
            my ($zero, $minus) = (0, 3);    # rows of 0 and -1
            is "$out->[$zero][1]",  '-Inf',   "$mode: log(0) is -inf";
            is "$out->[$minus][1]", 'NaN',    "$mode: log(-1) is nan";
            is "$out->[$minus][7]", 'NaN',    "$mode: sqrt(-1) is nan";
            is $out->[5][6],        2 + 2000, "$mode: floor and ceil";
            ok abs($out->[4][0] - exp(0.125)) < 1e-6, "$mode: exp";
        }
    };

    next unless gpu_available();

    subtest "exact: gpu and perl agree bit for bit ($type)" => sub {
        my ($gpu, $perl) = (run('gpu', 'exact', $type), run('perl', 'exact', $type));
        for my $k (0 .. $#NAMES) {
            my @bad = grep { !same($perl->[$_][$k], $gpu->[$_][$k]) } 0 .. $#in;
            is scalar @bad, 0, $NAMES[$k]
                or diag join "\n",
                map { "in=$in[$_] in2=$in2[$_]: perl=$perl->[$_][$k] gpu=$gpu->[$_][$k]" } @bad[ 0 .. 2 ];
        }
    };

    subtest "compat: gpu (CUDA math) and perl differ by a few ulp at most ($type)" => sub {
        my ($gpu, $perl) = (run('gpu', 'compat', $type), run('perl', 'compat', $type));
        for my $k (0 .. $#NAMES) {
            next if $NAMES[$k] =~ /pow/;    # the error of pow grows with the result; compared below
            my ($worst) = sort { $b <=> $a } map { ulps($perl->[$_][$k], $gpu->[$_][$k], $type) } 0 .. $#in;
            cmp_ok $worst, '<=', 4, "$NAMES[$k] (worst $worst ulp)";
        }
        my @bad = grep {
            my ($p, $g) = ($perl->[$_][5], $gpu->[$_][5]);
            !same($p, $g) && !(abs($p - $g) <= 1e-5 * abs($p))
        } 0 .. $#in;
        is scalar @bad, 0, 'pow within 1e-5 relative';
    };
}

subtest 'accuracy of the exact mode functions' => sub {

    # PerCUDA::Math against Perl's double precision functions
    my $out = run('perl', 'exact', 'd');
    my %worst;
    for my $i (0 .. $#in) {
        my ($v, $w) = ($in[$i], $in2[$i]);
        my %ref = (exp => exp($v / 4), sin => sin($v), cos => cos($v), atan2 => atan2($w, $v));
        $ref{log}  = log($v)  if $v > 0;
        $ref{pow}  = $v**$w   if $v > 0 && $v != 9**9**9 && $w == $w && abs($w) != 9**9**9;
        $ref{sqrt} = sqrt($v) if $v >= 0;
        for my $k (0 .. 5, 7) {
            my $r = $ref{ $NAMES[$k] } // next;
            next if ($k == 2 || $k == 3) && abs($v) > 2e8;    # the documented range of sin and cos
            next if $k == 5 && (abs($r) < 2**-1000 || abs($r) == 9**9**9);    # pow's own over- and underflow
            next if abs($r) > 1e300 || $r != $r || abs($r) == 9**9**9;
            my $got = $out->[$i][$k];
            my $u;
            if (abs($r) < 1e-3) {

                # no relative accuracy near a zero of the function (sin(pi)):
                # the absolute error counts, in ulps of 1.0
                $u = abs($got - $r) / 2**-52;
            }
            else {
                $u = ulps($got, $r, 'd');
            }
            $worst{ $NAMES[$k] } = $u if $u > ($worst{ $NAMES[$k] } // 0);
        }
    }
    for my $name (sort keys %worst) {
        my $limit = $name eq 'pow' ? 32 : $name eq 'sqrt' ? 0 : 4;    # sqrt is correctly rounded
        cmp_ok $worst{$name}, '<=', $limit, "$name within $limit ulp (worst $worst{$name})";
    }
};

# A reference for sin and cos of any finite double: x mod 2 pi with 1500 bits
# of pi in integers, then the series in Math::BigFloat.
my sub reference ($x) {
    state $scale = 1500;
    state $two   = Math::BigInt->new(2);
    state $pi    = Math::BigFloat->bpi(480)->bmul($two->copy->bpow($scale))->bfloor->as_int;
    my ($m, $e) = POSIX::frexp(abs $x);
    my $mi  = Math::BigInt->new(sprintf '%.0f', POSIX::ldexp($m, 53));
    my $sh  = $e - 53 + $scale;
    my $big = $sh >= 0 ? $mi->bmul($two->copy->bpow($sh)) : $mi->brsft(-$sh);
    my $r   = Math::BigFloat->new($big->bmod($pi->copy->bmul(2)))->bdiv($two->copy->bpow($scale), 60);
    my ($s, $c) = ($r->copy->bsin(50), $r->copy->bcos(50));
    $s->bneg if $x < 0;
    return ($s, $c);
}

# the error of a result in ulps of the exact value (of the type's precision)
my sub error_ulps ($got, $exact, $type) {
    my ($m, $e) = POSIX::frexp($exact->numify);
    my $ulp = Math::BigFloat->new(2)->bpow($e - ($type eq 'f' ? 24 : 53));
    return abs(Math::BigFloat->new(sprintf '%.40g', $got)->bsub($exact)->bdiv($ulp, 10)->numify);
}

subtest 'sin and cos of huge arguments stay within [-1, 1]' => sub {
    require PerCUDA::Math;
    srand 42;
    my %args = (
        f => [ (map { 2**$_ } 0 .. 127),  3.4028234663852886e38,  1e15, 1e30,  3e38, -1e30,  -3.4028234663852886e38 ],
        d => [ (map { 2**$_ } 0 .. 1023), 1.7976931348623157e308, 1e30, 1e300, 1e22, -1e300, -1.7976931348623157e308 ],
    );
    for my $type (qw(f d)) {
        my $top = $type eq 'f' ? 128 : 1024;
        push @{ $args{$type} },
            map { (rand() < 0.5 ? -1 : 1) * POSIX::ldexp(0.5 + rand(0.5), 1 + int rand($top - 1)) } 1 .. 500;
        @{ $args{$type} } = map { $type eq 'f' ? unpack('f', pack 'f', $_) : $_ } @{ $args{$type} };
        my ($sin, $cos) = map { PerCUDA::Math->can("${_}_$type") } qw(sin cos);
        my @bad;
        for my $v (@{ $args{$type} }) {
            for my $f ($sin, $cos) {
                my $r = $f->($v);
                push @bad, "$v: $r" unless $r == $r && abs($r) <= 1;
            }
        }
        is scalar(@bad), 0, "$type: |sin|, |cos| <= 1 for every finite argument (" . @{ $args{$type} } . ' tried)'
            or diag join "\n", @bad[ 0 .. 3 ];
    }
};

subtest 'sin and cos of huge arguments are accurate' => sub {
    require PerCUDA::Math;
    srand 7;
    my %args = (
        f => [ 12801, 3e4, 2**31, 1e15, 1e30, 3.4028234663852886e38, -3.4028234663852886e38, 2**100, 1e22 ],
        d => [
            2e8 + 1,                1e9, 2**40 + 1, 1e15, 1e22, 1e30,
            1.7976931348623157e308, -1.7976931348623157e308,
            1e300,                  2**100, 2**500, 2**1023,

            # the classic worst case of the reduction: x 2 / pi is
            # 0.xxx followed by 61 zero bits
            0x1.6ac5b262ca1ffp+849,
        ],
    );
    for my $type (qw(f d)) {
        my $top = $type eq 'f' ? 128 : 1024;

        # every exponent range, so that every bit of the table is used
        my $step = $type eq 'f' ? 5 : 17;
        push @{ $args{$type} }, map { POSIX::ldexp(0.5 + rand(0.5), $_) * (rand() < 0.5 ? -1 : 1) }
            map { 14 + $_ * $step } 0 .. int(($top - 14) / $step);
        my %worst;
        for my $v (map { $type eq 'f' ? unpack('f', pack 'f', $_) : $_ } @{ $args{$type} }) {
            my ($s, $c) = reference($v);
            for my $pair ([ sin => $s ], [ cos => $c ]) {
                my ($name, $exact) = @$pair;
                my $got = PerCUDA::Math->can("${name}_$type")->($v);
                my $u   = error_ulps($got, $exact, $type);
                $worst{$name} = $u if $u > ($worst{$name} // 0);
                cmp_ok $u, '<=', 1.5, "$type $name($v) within 1.5 ulp" if $u > 1.5;
            }
        }
        cmp_ok $worst{$_}, '<=', 1.5, sprintf '%s %s of huge arguments within 1.5 ulp (worst %.2f)', $type, $_,
            $worst{$_}
            for qw(sin cos);
    }
    is PerCUDA::Math::sin_d(0x1.6ac5b262ca1ffp+849), 1, 'sin of the worst case is 1 to the last bit';
    my ($hs, $hc) = reference(0x1.6ac5b262ca1ffp+849);
    cmp_ok error_ulps(PerCUDA::Math::cos_d(0x1.6ac5b262ca1ffp+849), $hc, 'd'), '<', 1,
        'cos of the worst case keeps all its (tiny) significant bits';
};

subtest '2/pi table' => sub {
    my $pi   = Math::BigFloat->bpi(480);
    my $want = (Math::BigFloat->new(2)->bdiv($pi, 480)->bmul(Math::BigInt->new(2)->bpow(1240)))->bfloor->as_int->as_hex;
    $want =~ s/\A0x//;
    is $PerCUDA::Math::TWO_OVER_PI, $want, 'the 1240 bits of 2/pi';
};

subtest 'sin and cos within the old range are unchanged' => sub {

    # computed by the code before the reduction of huge arguments was added
    my @old = (
        [ 'd', 0.10000000000000001,  0.099833416646828155,    0.99500416527802571 ],
        [ 'd',  0.5,                 0.47942553860420301,     0.87758256189037276 ],
        [ 'd', 0.78539816339744828,  0.70710678118654746,     0.70710678118654757 ],
        [ 'd',  1,                   0.8414709848078965,      0.54030230586813977 ],
        [ 'd',  1.5707963267948966,  1,                       6.123233995736766e-17 ],
        [ 'd',  2.5,                 0.59847214410395644,    -0.8011436155469337 ],
        [ 'd',  3.1415926535897931,  1.2246467991473532e-16, -1 ],
        [ 'd',  4.7000000000000002, -0.99992325756410083,    -0.01238866346289056 ],
        [ 'd',  6.2831853071795862, -2.4492935982947064e-16,  1 ],
        [ 'd',  10.5,               -0.87969575997167004,    -0.47553692799599256 ],
        [ 'd',  100.25,             -0.27728285645485135,     0.96078833127606122 ],
        [ 'd',  355,                -3.0144353359488451e-05, -0.99999999954565899 ],
        [ 'd',  1234.5678,           0.078033449200020269,   -0.99695074141401185 ],
        [ 'd',  31415.926534999999, -8.97933690806224e-07,    0.99999999999959688 ],
        [ 'd', -2.75,               -0.38166099205233167,    -0.92430237863246356 ],
        [ 'd', -77.700000000000003, -0.74452052101982491,    -0.667599575928841 ],
        [ 'd',  65536.5,             0.26127855972203412,    -0.96526344291575628 ],
        [ 'd',  1000000.25,         -0.10735686657997945,     0.99422055058127246 ],
        [ 'd',  12345678.9,         -0.89730681248125987,     0.44140739037166243 ],
        [ 'd', -98765432.099999994,  0.98800276822792588,    -0.15443616795930754 ],
        [ 'd',  199000000,          -0.89182423278222178,    -0.45238207062438002 ],
        [ 'd',  199999900,          -0.95650106525010647,    -0.29172883329457094 ],
        [ 'd',  200000000,          -0.67708746222703275,    -0.73590255366791357 ],
        [ 'd', -200000000,           0.67708746222703275,    -0.73590255366791357 ],
        [ 'f', 0.10000000149011612,  0.099833421409130096,    0.99500417709350586 ],
        [ 'f',  0.5,                 0.47942554950714111,     0.87758255004882812 ],
        [ 'f', 0.78539818525314331,  0.7071068286895752,      0.70710676908493042 ],
        [ 'f',  1,                   0.84147095680236816,     0.54030227661132812 ],
        [ 'f',  1.5707963705062866,  1,                      -4.3711388286737929e-08 ],
        [ 'f',  2.5,                 0.59847217798233032,    -0.8011435866355896 ],
        [ 'f',  3.1415927410125732, -8.7422776573475858e-08, -1 ],
        [ 'f',  4.6999998092651367, -0.9999232292175293,     -0.012388854287564754 ],
        [ 'f',  6.2831854820251465,  1.7484555314695172e-07,  1 ],
        [ 'f',  10.5,               -0.87969577312469482,    -0.47553694248199463 ],
        [ 'f',  100.25,             -0.27728286385536194,     0.9607883095741272 ],
        [ 'f',  355,                -3.0144354241201654e-05, -1 ],
        [ 'f',  1234.5677490234375,  0.078084267675876617,   -0.99694675207138062 ],
        [ 'f',  8192.5,             -0.69874423742294312,     0.71537160873413086 ],
        [ 'f', -2.75,               -0.38166099786758423,    -0.92430239915847778 ],
        [ 'f', -77.699996948242188, -0.7445225715637207,     -0.66759729385375977 ],
        [ 'f',  12000.25,           -0.59232115745544434,     0.80570197105407715 ],
        [ 'f', -12345.5,             0.81869149208068848,     0.57423365116119385 ],
        [ 'f',  12799.5,             0.6064031720161438,      0.79515731334686279 ],
        [ 'f',  12800,               0.91338753700256348,     0.40709111094474792 ],
    );
    for my $row (@old) {
        my ($type, $x, $sin, $cos) = @$row;
        is PerCUDA::Math->can("sin_$type")->($x), $sin, "sin_$type($x)";
        is PerCUDA::Math->can("cos_$type")->($x), $cos, "cos_$type($x)";
    }
};

subtest 'special inputs through the perl engine' => sub {
    my $nan = 9**9**9 - 9**9**9;
    for my $mode (qw(compat exact)) {
        my $out = run('perl', $mode, 'd');
        my ($i) = grep { $in[$_] != $in[$_] } 0 .. $#in;
        is [ map { "$_" } @{ $out->[$i] }[ 0 .. 5, 7 ] ], [ ('NaN') x 6, 'NaN' ], "$mode: nan in, nan out"
            unless $in2[$i] == 0;
        my ($tiny) = grep { $in[$_] == 2**-1074 } 0 .. $#in;
        is $out->[$tiny][7], sqrt(2**-1074), "$mode: sqrt of the smallest subnormal";
        is $out->[$tiny][2], 2**-1074,       "$mode: sin of a subnormal is the subnormal" if $mode eq 'exact';
    }
};

subtest 'C99 Annex F special cases of pow and atan2' => sub {
    require PerCUDA::Math;
    my $inf = 9**9**9;
    my $nz  = $PerCUDA::Math::NZERO;
    my $nan = $PerCUDA::Math::NAN;
    my sub show ($v) {
        return
              $v != $v    ? 'nan'
            : $v == $inf  ? '+inf'
            : $v == -$inf ? '-inf'
            : $v == 0     ? (PerCUDA::Math::signbit($v) ? '-0' : '+0')
            :               $v;
    }
    my @pow = (

        # x, y, expected
        [ $nz,   3,    '-0' ],   [ $nz,   -3,    '-inf' ], [ 0,     3,     '+0' ],   [ 0,     -3,    '+inf' ],
        [ $nz,   2,    '+0' ],   [ $nz,   -2,    '+inf' ], [ $nz,   0.5,   '+0' ],   [ $nz,   -0.5,  '+inf' ],
        [ $nz,   $inf, '+0' ],   [ $nz,   -$inf, '+inf' ], [ 0,     -$inf, '+inf' ], [ $nz,    1e30, '+0' ],
        [ -$inf,  3,   '-inf' ], [ -$inf,  2,    '+inf' ], [ -$inf,  0.5,  '+inf' ], [ -$inf,  2.5,  '+inf' ],
        [ -$inf, -3,   '-0' ],   [ -$inf, -2,    '+0' ],   [ -$inf, -0.5,  '+0' ],   [ -$inf, -2.5,  '+0' ],
        [ -$inf, $inf, '+inf' ], [ -$inf, -$inf, '+0' ],   [ $inf,  -2,    '+0' ],   [ $inf,   2.5,  '+inf' ],
        [ -1,    $inf, 1 ],      [ -1,    -$inf, 1 ],      [ 1,     $inf,  1 ],      [ 1,     $nan,  1 ],
        [ $nan,  0,    1 ],      [ $nz,   0,     1 ],      [ -$inf, 0,     1 ],      [ $nan,  2,     'nan' ],
        [  2,    $nan, 'nan' ],  [ -2,    0.5,   'nan' ],  [ -0.5,  $inf,  '+0' ],   [ -0.5,  -$inf, '+inf' ],
        [  2,    $inf, '+inf' ], [  2,    -$inf, '+0' ],   [  0.5,  $inf,  '+0' ],   [  0.5,  -$inf, '+inf' ],
        [ -2,    $inf, '+inf' ], [ -2,    -3,    -0.125 ], [ -2,    3,     -8 ],
    );
    for my $type (qw(f d)) {
        my $fn = \&{"PerCUDA::Math::pow_$type"};
        for my $c (@pow) {
            my ($x, $y, $want) = @$c;
            is show($fn->($x, $y)), $want, "pow_$type(" . show($x) . ', ' . show($y) . ") is $want";
        }
        my $at    = \&{"PerCUDA::Math::atan2_$type"};
        my $pi    = atan2(0, -1);
        my @atan2 = (

            # y, x, expected
            [ $nz, 1,   '-0' ], [ $nz, 0,   '-0' ], [ $nz, $inf, '-0' ], [ 0,  1, '+0' ], [ 0,   0,     '+0' ],
            [ 0,   $nz, $pi ],  [ $nz, $nz, -$pi ], [ $nz, -1,   -$pi ], [ 0, -1, $pi ],  [ $nz, -$inf, -$pi ],
        );
        for my $c (@atan2) {
            my ($y, $x, $want) = @$c;
            my $raw = $at->($y, $x);
            my $got = show($raw);
            if ($want =~ /\A[-+](?:0|inf)\z/) {
                is $got, $want, "atan2_$type(" . show($y) . ', ' . show($x) . ") is $want";
            }
            else {
                cmp_ok abs($raw - $want), '<', 1e-6,
                    "atan2_$type(" . show($y) . ', ' . show($x) . ') is ' . sprintf('%.4f', $want);
            }
        }
    }
};

subtest 'random() converts a float argument as the GPU does in every mode' => sub {
    my @v = (1e10, -1e10, 3e9, 2147483647.0, 1e30, 9**9**9, -9**9**9, 5.7);
    my %out;
    for my $mode (qw(fast compat)) {
        my $r = PerCUDA->new(
            engine   => 'perl',
            mode     => $mode,
            size     => 'a',
            argument => [ a => 'f', o => 'f' ],
            returns  => ['o'],
            source   => 'my $i = thread_index(); $o->[$i] = random(7, $a->[$i]);',
        );
        $out{$mode} = $r->run([@v], [ (0) x @v ]);
    }
    is $out{fast}, $out{compat}, 'saturating conversion in fast mode too';
};

like dies { PerCUDA->new(mode => 'slow', argument => [ a => 'f' ], source => 'my $x = thread_index(); $a->[$x] = 1;') },
    qr/mode must be/,
    'rejects unknown modes';

done_testing;
