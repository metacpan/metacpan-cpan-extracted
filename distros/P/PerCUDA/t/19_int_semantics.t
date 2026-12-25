use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest;
use PerCUDA;

# The int and conversion rules of the kernel language, where C++ leaves the
# behavior undefined (and NVRTC exploits it) and Perl would differ: each case
# runs on every available engine and must give the expected values, which
# are the GPU's.

my $INF           = 9**9**9;
my $NAN           = -sin($INF);
my $INT_MAX       = 2147483647;
my $INT_MIN       = -2147483648;
my $NEGATIVE_ZERO = unpack 'd', pack 'Q', 1 << 63;
my sub i32 ($v) { return (($v + 2**31) % 2**32) - 2**31 }

my sub run_kernel ($engine, $source, $in, %opt) {
    my $types = delete $opt{types} // [ in => 'i', out => 'i' ];
    my $r     = PerCUDA->new(
        engine   => $engine,
        argument => $types,
        returns  => ['out'],
        size     => [ scalar @$in ],
        source   => $source,
        %opt
    );
    return scalar $r->run($in, []);
}

my @CASES = (
    {
        name   => 'int overflow wraps around, also in comparisons the compiler could fold',
        source => 'my $x = thread_index(); my $a = $in->[$x]; $out->[$x] = ($a + 1 > $a) ? 1 : 2;',
        in     => [ $INT_MAX, 5, $INT_MIN ],
        expect => [ 2,        1, 1 ],
    },
    {
        name   => 'negation, multiplication, ++ and abs wrap around',
        source => 'my $x = thread_index(); my $a = $in->[$x]; my $b = $a; $b++;'
            . ' $out->[$x] = (-$a == $a) * 1000 + ($b < $a) * 100 + (abs($a) < 0) * 10 + ($a * 2 == 0 && $a != 0);',
        in     => [ $INT_MIN, $INT_MAX, 7 ],
        expect => [ 1011,     100,      0 ],
    },
    {
        name   => 'shift amounts outside 0..31 shift every bit out',
        source =>
            'my $x = thread_index(); my $v = $in->[$x]; $out->[$x] = (1 << $v) + (8 >> $v) * 1000 + ((-8) >> $v) * 10;',
        in     => [ -1,  0,         1,         31,               32,  40 ],
        expect => [ -10, 8001 - 80, 4002 - 40, i32(2**31 - 10), -10, -10 ],
    },
    {
        name   => 'constant shift amounts of 32 or more',
        source => 'my $x = thread_index(); my $a = $in->[$x]; $out->[$x] = (2.0 < $a) ? 100 : $a >> ((100.0) & 63);',
        in     => [ 1, 2, 3 ],
        expect => [ 0, 0, 100 ],
    },
    {
        name   => 'float to int saturates, nan converts to 0',
        types  => [ in => 'f', out => 'i' ],
        source => 'my $x = thread_index(); $out->[$x] = $in->[$x];',
        in     => [ 1e10,     -1e10,    $NAN, $INF,     -$INF,    2.9, -2.9 ],
        expect => [ $INT_MAX, $INT_MIN, 0,    $INT_MAX, $INT_MIN, 2,   -2 ],
    },
    {
        name   => 'int(), bit operations, ~ and indices convert floats the same way',
        types  => [ in => 'f', out => 'i' ],
        source => 'my $x = thread_index(); my $v = $in->[$x];'
            . ' $out->[$x] = (int($v) == 2147483647) * 100 + (($v | 0) == 2147483647) * 10 + (~$v == -2147483648);',
        in     => [ 3e9, 1.5 ],
        expect => [ 111, 0 ],
    },
    {
        name   => '% with float operands converts them to 64-bit ints',
        types  => [ in => 'f', out => 'i' ],
        source => 'my $x = thread_index(); $out->[$x] = $in->[$x] % 7;',
        in     => [ 1e10,            -1e10,            $INF,                    $NAN, 9.9 ],
        expect => [ 10000000000 % 7, -10000000000 % 7, 9223372036854775807 % 7, 0,    2 ],
    },
    {
        name   => 'int literals are 32-bit: 2**31 and above wrap around',
        source => 'my $x = thread_index(); my $m = 0xFFFFFFFF; my $y = 3000000000;'
            . ' $out->[$x] = ($m == -1) * 10 + ($m >> 28 == -1) + ($x ? $y : 2147483648);',
        in     => [ 0,             1 ],
        expect => [ 11 + $INT_MIN, 11 - 1294967296 ],
    },
    {
        name   => 'a leading zero means octal',
        source => 'my $x = thread_index(); $out->[$x] = 010 + 0x10 + 0b10;',
        in     => [0],
        expect => [26],
    },
    {
        name   => 'an int compared with a float is converted to float first',
        types  => [ in => 'f', out => 'i' ],
        source =>
            'my $x = thread_index(); my $w = 16777217; my $v = $in->[$x]; $out->[$x] = ($w == $v) * 10 + ($w > $v);',
        in     => [ 16777216, 1 ],
        expect => [ 10,       1 ],
    },
    {
        name   => '0 ** -n is inf instead of dying',
        types  => [ in => 'f', out => 'f' ],
        source => 'my $x = thread_index(); my $n = -1; $out->[$x] = $in->[$x] ** -1 + $in->[$x] ** $n;',
        in     => [ 0,    2 ],
        expect => [ $INF, 1 ],
    },
    {
        name   => '(-0.0) ** n keeps the sign of zero',
        types  => [ in => 'f', out => 'f' ],
        source =>
            'my $x = thread_index(); my $v = $in->[$x]; my $n = -3; $out->[$x] = $v ** -3 + $v ** $n * 0.5 + $v ** 3;',
        in     => [ $NEGATIVE_ZERO, 0 ],
        expect => [ -$INF,          $INF ],
    },
    {
        name   => 'foreach bounds convert floats like the GPU: saturated, nan as 0',
        types  => [ in => 'f', out => 'i' ],
        source => 'my $x = thread_index(); my $v = $in->[$x]; my $s = 0;'
            . ' for my $i ($v .. 3) { $s++; last if $s > 4; }'
            . ' for my $i (2147483646 .. $v) { $s += 10; last if $s > 40; } $out->[$x] = $s;',
        in     => [ $INF, $NAN, 1e10, -$INF, 2147483647 ],
        expect => [ 20,   4,    20,   5,     20 ],
    },
    {
        name   => 'compound assignments and ++ evaluate the element once',
        source => 'my $x = thread_index(); if ($x == 0) { my $k = 0; $out->[$k++] += 5; $out->[$k++]++;'
            . ' $out->[$k++] ||= 7; $out->[3] = $k; }',
        in     => [ 0, 0, 0, 0 ],
        expect => [ 5, 1, 7, 3 ],
    },
    {
        name   => 'float literals beyond the single precision range are inf, below it 0',
        types  => [ in => 'f', out => 'f' ],
        source => 'my $x = thread_index(); $out->[$x] = ($x ? 1e-50 : 1e39) + $in->[$x];',
        in     => [ 0,    0 ],
        expect => [ $INF, 0 ],
    },
    {
        name   => 'a foreach range up to 2147483647 ends',
        source =>
            'my $x = thread_index(); my $s = 0; for my $i (2147483646 .. 2147483647) { $s += 1; } $out->[$x] = $s;',
        in     => [0],
        expect => [2],
    },
    {
        name   => 'a loop up to 2147483647 wraps around as on the GPU',
        source => 'my $x = thread_index(); my $s = 0;'
            . ' for (my $i = 2147483646; $i <= 2147483647; $i++) { $s++; last if $s > 5; } $out->[$x] = $s;',
        in     => [0],
        expect => [6],
    },
);

for my $case (@CASES) {
    subtest $case->{name} => sub {
        for my $engine (both_engines()) {
            my %opt = (types => $case->{types}) x !!$case->{types};
            is run_kernel($engine, $case->{source}, $case->{in}, %opt), $case->{expect}, $engine;
        }
    };
}

subtest 'compound assignments to elements of a written 2-D array' => sub {
    for my $engine (both_engines()) {
        for my $mode (qw(compat exact fast)) {
            my $r = PerCUDA->new(
                engine   => $engine,
                mode     => $mode,
                argument => [ out => 'f', m => 'i' ],
                returns  => [ 'out', 'm' ],
                source   => 'my ($i, $j) = thread_index(); $out->[$i][$j] += 0.25; $out->[$i][$j] *= 2;'
                    . ' $m->[$i][$j] <<= 3; $m->[$i][$j] -= $j;',
            );
            my ($out, $m) = $r->run([ [ 1, 1, 1 ], [ 1, 1, 1 ] ], [ [ 1, 1, 1 ], [ 1, 1, 1 ] ]);
            is $out, [ ([ (2.5) x 3 ]) x 2 ], "$engine $mode: float";
            is $m,   [ ([ 8, 7, 6 ]) x 2 ],   "$engine $mode: int";
        }
    }
};

subtest 'scalar arguments convert as array elements do' => sub {
    for my $engine (both_engines()) {
        my $r = PerCUDA->new(
            engine   => $engine,
            argument => [ out => 'i', n => 'i', f => 'f' ],
            returns  => ['out'],
            size     => [2],
            source   => 'my $x = thread_index(); $out->[$x] = $x ? $f : $n;',
        );
        is scalar $r->run([], 1.5,             2.5),      [  1,          2 ], "$engine: fractions are cut toward zero";
        is scalar $r->run([], 2147483647.9,    undef),    [  2147483647, 0 ], "$engine: the top of the range, undef";
        is scalar $r->run([], -2.5,            '  7.5 '), [ -2,          7 ], "$engine: negative, padded number";
        is scalar $r->run([], '-2147483648.9', '1e3'),    [ -2147483648, 1000 ], "$engine: the bottom, text";

        # what the int does not take is an error, as the driver's (reported at the caller of run)
        my $file = qr/ at \Q${\__FILE__}/;
        for my $case (
            [  3e9,        'outside -2147483648..2147483647' ],
            [ -2147483649, 'outside -2147483648..2147483647' ],
            [ 2**32 + 5,   'outside -2147483648..2147483647' ],
            [ $INF,        'not an integer' ],
            [ -$INF,       'not an integer' ],
            [ $NAN,        'not an integer' ],
            [ 'abc',       'not a number' ],
            [ '12abc',     'not a number' ]
            )
        {
            my ($value, $why) = @$case;
            is [ dies { $r->run([], $value, 1) } =~ /\A(.*?)$file/s ],
                ["PerCUDA: argument 'n': Invalid i32 value: $value ($why)"], "$engine: n = $value";
        }
        like dies { $r->run([], 1, 'abc') },
            qr/\APerCUDA: argument 'f': Invalid f32 value: abc \(not a number\)$file/, "$engine: text for a float";
    }
};

subtest 'rejected literals and expressions' => sub {
    my sub fails ($source) {
        return dies { PerCUDA->new(engine => 'perl', argument => [ out => 'i' ], size => [1], source => $source) };
    }
    like fails('my $x = thread_index(); $out->[$x] = 4294967296;'), qr/does not fit in 32 bits/, '2**32';
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    like fails('my $x = thread_index(); $out->[$x] = 0x1_0000_0000;'), qr/does not fit in 32 bits/, 'hex 2**32';
    is \@warnings, [], 'without a portability warning';
    like fails('my $x = thread_index(); $out->[$x] = 0x1234567890abcdef12;'), qr/does not fit in 32 bits/,
        'hex of 17+ digits';
    like fails('my $x = thread_index(); $out->[$x] = 0b' . ('1' x 70) . ';'), qr/does not fit in 32 bits/,
        'binary of 70 digits';
    is \@warnings, [], 'without an overflow warning';
    like fails('my $x = thread_index(); $out->[$x] = 09;'),           qr/illegal octal digit/, 'octal 09';
    like fails('my $x = thread_index(); $out->[$x] = 1 < $x < 3;'),   qr/chained comparisons/, 'a < b < c';
    like fails('my $x = thread_index(); $out->[$x] = 1 == $x == 1;'), qr/chained comparisons/, 'a == b == c';
    ok lives {
        PerCUDA->new(
            engine   => 'perl',
            argument => [ out => 'i' ],
            size     => [1],
            source   => 'my $x = thread_index(); $out->[$x] = (1 < $x) < 3;'
        )
    }, 'parentheses are fine';
};

done_testing;
