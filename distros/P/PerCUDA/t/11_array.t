use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest;
use PerCUDA;

my $LIFE = <<'K';
my ($x, $y) = thread_index();
my ($size_x, $size_y) = grid_size();
my $n = 0;
for my $dx (-1 .. 1) {
    for my $dy (-1 .. 1) {
        next if $dx == 0 && $dy == 0;
        $n += $cur->[($x + $dx + $size_x) % $size_x][($y + $dy + $size_y) % $size_y];
    }
}
$next->[$x][$y] = $n == 3 || ($n == 2 && $cur->[$x][$y]) ? 1 : 0;
K

my sub life ($engine, %args) {
    return PerCUDA->new(
        engine   => $engine,
        size     => 'cur',
        argument => [ cur => 'i', next => 'i' ],
        returns  => ['next'],
        source   => $LIFE,
        %args,
    );
}

my $glider = [ map { [ (0) x 8 ] } 1 .. 6 ];
$glider->[0][1] = $glider->[1][2] = $glider->[2][0] = $glider->[2][1] = $glider->[2][2] = 1;

# Reference: 12 steps with nested arrays on the perl engine.
my $expected = do {
    my $r = life('perl');
    my ($cur, $next) = ([ map { [@$_] } @$glider ], []);
    for (1 .. 12) { $r->run($cur, $next); ($cur, $next) = ($next, $cur) }
    $cur;
};

for my $engine (both_engines()) {
    subtest $engine => sub {
        my $r    = life($engine);
        my $cur  = $r->array($glider, type => 'i');
        my $next = $r->array(type => 'i', dims => [ 6, 8 ]);
        is $cur->dims,   [ 6, 8 ],                       'dims, outermost first';
        is $cur->type,   'int',                          'type';
        is $cur->engine, $engine,                        'engine';
        is $next->get,   [ map { [ (0) x 8 ] } 1 .. 6 ], 'dims => [...] makes zeros';

        my $result = $r->run($cur, $next);
        ref_is $result, $next, 'run returns the device array given for the returns';
        ($cur, $next) = ($next, $cur);
        for (2 .. 12) { $r->run($cur, $next); ($cur, $next) = ($next, $cur) }
        is $cur->get, $expected, '12 steps on the device match nested arrays';

        my $into = [ [9] ];
        ref_is $cur->get(into => $into), $into, 'get(into => $array) returns that array';
        is $into,           $expected, 'and fills it';
        is $glider->[2][2], 1,         'the source array is left unchanged';

        is scalar $r->run($r->array($glider, type => 'i'), []), life('perl')->run($glider, []),
            'a device input with a nested returns';

        like dies { $r->run($r->array($glider, type => 'f'), $next) }, qr/'cur' must be of type int, not float/,
            'type is checked';
        like dies { $r->run($cur, $r->array([ 1, 2 ], type => 'i')) }, qr/'next' must have 2 dimensions/,
            'rank is checked';
        like dies { $r->run($cur, $cur) }, qr/same array is passed for 'cur' and 'next'/,
            'an array written by the kernel cannot be another argument too';
        is $r->array($glider)->type, 'float', 'without a type: float';
        like dies { $r->array(type => 'i', dims => []) }, qr/needs data or dims/, 'dims are checked';
        like dies { $r->array([], type => 'i') }, qr/non-empty/, 'data must not be empty';
    };
}

subtest 'mixed with nested arrays, and written device arrays outside returns' => sub {
    for my $engine (both_engines()) {
        my $r = PerCUDA->new(
            engine   => $engine,
            argument => [ in => 'f', tmp => 'f', out => 'f' ],
            returns  => ['out'],
            source   => 'my $x = thread_index(); $tmp->[$x] = $in->[$x] * 2; $out->[$x] = $tmp->[$x] + 1;',
        );
        my $tmp = $r->array(type => 'f', dims => [4]);
        is scalar $r->run([ 1 .. 4 ], $tmp, []), [ 3, 5, 7, 9 ], "$engine: nested returns";
        is $tmp->get, [ 2, 4, 6, 8 ], "$engine: a device array is written in place even outside returns";
    }
};

subtest 'perl_processes with device arrays' => sub {
    my $r    = life('perl', perl_processes => 3);
    my $cur  = $r->array($glider, type => 'i');
    my $next = $r->array(type => 'i', dims => [ 6, 8 ]);
    for (1 .. 12) { $r->run($cur, $next); ($cur, $next) = ($next, $cur) }
    is $cur->get, $expected, 'same result';
};

SKIP: {
    skip 'needs both engines', 1 unless gpu_available();
    my $perl_array = life('perl')->array($glider, type => 'i');
    like dies { life('gpu')->run($perl_array, []) }, qr/belongs to the perl engine, not gpu/, 'engines do not mix';
}

subtest 'int input is truncated and range-checked, with the driver message' => sub {
    test_seed(11);    # the random values below
    my $inf = 9**9**9;
    my $nan = $inf - $inf;
    my $int = sub ($values) { PerCUDA::Data::convert_array($values, 1, 'i') };

    # fractions are cut toward zero, undef is 0, the whole 32-bit range is fine
    my @fine = (
        0, 1, -1, 3.7, -3.7, 2**31 - 1,
        -2**31, 2147483647.9, -2147483648.9, -0.0, -0.5, 1e-300, undef, ' 7 ', '1e3', '-17.9', '12', '2147483647',
        map { (rand() - 0.5) * 2**32 } 1 .. 1000
    );
    is $int->([@fine]), [ map { defined $_ ? int $_ : 0 } @fine ], 'values that fit (also the slow path)';
    my @plain = map { int((rand() - 0.5) * 2**32) } 1 .. 1000;
    is $int->([@plain]), [@plain], 'plain integers (the fast path)';

    # the first element that does not fit, with the message of CUDA::DriverAPI's write_array
    my @outside = (
        2**31,
        -2**31 - 1,
        2**32 + 5,
        -2**32 - 5,
        2**53, 2**63, 2**64, -2**64, 1e20, -1e20, 18446744073709551615,
        -9223372036854775808, 4294967295.9, -2147483649.5, '4294967296', '1e10', '-3e9'
    );
    my @problem = (
        (map { [ $_, 'outside -2147483648..2147483647' ] } @outside),
        (map { [ $_, 'not an integer' ] } $inf, -$inf,   $nan),
        (map { [ $_, 'not a number' ] } 'abc',  '12abc', '', '0x10', '1_000'),
    );
    for my $case (@problem) {
        my ($value, $why) = @$case;
        is dies { $int->([ 1, $value, 2 ]) }, "Invalid i32 element [1]: $value ($why)\n", "[1, $value]: $why";
    }
    is dies { PerCUDA::Data::convert_array([ [ 1, 2 ], [ 3, 'x' ] ], 2, 'i') },
        "Invalid i32 element [1][1]: x (not a number)\n", 'the path of a nested element';

    # the driver's own verdict, where it is installed (its private check, with truncate)
    SKIP: {
        skip 'CUDA::DriverAPI with the strict rule is not installed', 1
            unless eval { require CUDA::DriverAPI; CUDA::DriverAPI->can('_element_problem') };
        my @values = grep { defined } @fine, map { $_->[0] } @problem;    # (undef is 0 in an array)
        is [ map { PerCUDA::Data::element_problem('i', $_) } @values ],
            [ map { CUDA::DriverAPI::_element_problem('i32', $_, 1) } @values ], 'the same verdicts as the driver';
    }

    # and as the caller of the public entry points sees it
    like dies { PerCUDA::array([ 1, 3e9 ], type => 'int') },
        qr/\APerCUDA: array data: Invalid i32 element \[1\]: 3000000000 \(outside -2147483648\.\.2147483647\) at \Q${\__FILE__}/,
        'array() reports at the caller';
};

done_testing;
