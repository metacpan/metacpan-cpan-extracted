use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest;
use PerCUDA;

my sub run_double ($source, %args) {
    return PerCUDA->new(
        engine    => 'perl',
        precision => 'double',
        size      => 'o',
        argument  => [ o => 'double' ],
        returns   => ['o'],
        source    => 'my $i = thread_index(); ' . $source,
        %args,
    )->run([ (0) x 3 ]);
}

subtest '|| and && with a side effect give the deciding operand' => sub {
    is run_double('my $k = 0; my $v = 7 || $k++; $o->[$i] = $v;'),          [ 7,   7,   7 ],   '7 || $k++';
    is run_double('my $k = 5; $o->[$i] = ($k || ($k = 1)) + 0.5;'),         [ 5.5, 5.5, 5.5 ], '($k || ($k = 1)) + 0.5';
    is run_double('my $k = 0; $o->[$i] = ($k || ($k = 1)) + 0.5;'),         [ 1.5, 1.5, 1.5 ], 'right operand decides';
    is run_double('my $k = 4; my $v = ($k++ && 2.5); $o->[$i] = $v + $k;'), [ 7.5, 7.5, 7.5 ], '&& with $k++';
    is run_double('my $k = 0; my $v = ($k++ && 2.5); $o->[$i] = $v + $k;'), [ 1,   1, 1 ], '&& false: the left operand';
    is run_double('my $k = 3; $o->[$i] = ($k++ || 9) + 0.25;'),             [ 3.25, 3.25, 3.25 ], '$k++ || 9';
    is run_double('my $k = 0; my $r = 2.5 || $k++; $o->[$i] = $r + $k;'), [ 2.5, 2.5, 2.5 ],
        'the right side is not run';

    my $source = PerCUDA->new(
        engine   => 'perl',
        size     => 'o',
        argument => [ o => 'int' ],
        returns  => ['o'],
        source   => 'my $i = thread_index(); my $k = 3; $o->[$i] = $k++ || 9;'
    )->cuda_source;
    like $source, qr/\[&\]\(\) -> int \{ int percuda_ref\d+ = /, 'CUDA keeps the left operand in a temporary';
};

subtest '** of integer literals has the exact value' => sub {
    is run_double('$o->[$i] = 1.0 / 2 ** 32;'), [ (1 / 2**32) x 3 ],      '2 ** 32 is a float beyond 32 bits';
    is run_double('$o->[$i] = 2 ** 31 + 0.5;'), [ (-(2**31) + 0.5) x 3 ], '2 ** 31 wraps like the literal 2147483648';
    is run_double('my $m = -1; $o->[$i] = $m & 2 ** 31;'), [ (-(2**31)) x 3 ],  '2 ** 31 as a mask';
    is run_double('$o->[$i] = 10 ** 10;'),                 [ (10**10) x 3 ],    '10 ** 10';
    is run_double('$o->[$i] = (-2) ** 33;'),               [ (-(2**33)) x 3 ],  '(-2) ** 33';
    is run_double('$o->[$i] = (2 ** 16) ** 2;'),           [ (2**32) x 3 ],     'nested';
    is run_double('$o->[$i] = 2 ** 31 - 1;'),              [ (2**31 - 1) x 3 ], '2 ** 31 - 1';
    is run_double('$o->[$i] = -2 ** 31;'),                 [ (-(2**31)) x 3 ],  '-2 ** 31';
    is run_double('$o->[$i] = 3 ** 4;'),                   [ (81) x 3 ],        'small powers stay';

    my $ints = PerCUDA->new(
        engine   => 'perl',
        size     => 'o',
        argument => [ o => 'int', n => 'int' ],
        returns  => ['o'],
        source   => 'my $i = thread_index(); $o->[$i] = $n ** 32 + 2 ** 4;'
    );
    is $ints->run([ 0, 0 ], 3), [ (unpack 'l', pack 'L', (3**32 + 16) % 2**32) x 2 ], 'variables still wrap';
};

subtest '=~ and !~ are rejected, not read as = ~' => sub {
    for my $op ('=~', '!~') {
        like dies { run_double("my \$x = 1; \$x $op 5; \$o->[\$i] = \$x;") },
            qr/regular expression matching \(\Q$op\E\) is not supported/,
            "\$x $op 5";
    }
    is run_double('my $x = 1; $x = ~5; $o->[$i] = $x;'), [ (-6) x 3 ], '= ~ with a space still works';
    is run_double('my $m = -1; $o->[$i] = !~$m;'),       [ (1) x 3 ],  '!~ where a term is expected is ! of ~';
    is run_double('my $m = 0; $o->[$i] = !~$m;'),        [ (0) x 3 ],  '!~ of a value whose ~ is true';
};

subtest 'a constant is the number it has in Perl' => sub {
    for my $value (-1640531527, -2**31, 2**31 - 1, 7) {
        my $literal = $value < 0 ? "($value)" : $value;
        my @got     = map {
            PerCUDA->new(
                engine   => 'perl',
                size     => 'o',
                argument => [ o => 'int' ],
                returns  => ['o'],
                @$_
            )->run([ 0, 0, 0 ])
            } [ constant => { G => $value }, source => 'my $i = thread_index(); $o->[$i] = ($i * G + 1) ^ 5;' ],
            [ source => "my \$i = thread_index(); \$o->[\$i] = (\$i * $literal + 1) ^ 5;" ];
        is $got[0], $got[1], "constant $value is the int literal";
    }
    is run_double('$o->[$i] = $i + BIG;', constant => { BIG => 4_000_000_000 }), [ map { 4_000_000_000 + $_ } 0 .. 2 ],
        'beyond 32 bits it stays the same number (a float)';
};

sub scale : GPU({ engine => 'perl' }) ($o, $s) {
    my ($i) = thread_index();
    $o->[$i] = $s * 2;
    for my $k (0 .. 1) {
        my $s = $k;
        $o->[$s] += 0;
    }
}

sub bound : GPU({ engine => 'perl', size => 'o' }) ($o, $n) {
    my $i = thread_index();
    return if $i >= $n;
    $o->[$i] = $i + 1;
}

subtest 'untyped arguments are typed by symbol' => sub {
    is scale([ 0, 0, 0 ], 1.5), [ 3, 3, 3 ], 'a shadowing my $s does not make the argument an int';
    is bound([ 0, 0, 0, 0 ], 2.5), [ 1, 2, 3, 0 ], 'a scalar compared with the thread index stays a float';
};

subtest 'my with a statement modifier is rejected' => sub {
    for my $stmt ('my $x = 5 if $i > 2;', 'my $x = 5 unless $i > 2;', 'my $x if $i;') {
        like dies { run_double("$stmt \$o->[\$i] = 1;") },
            qr/my with a statement modifier is not supported at kernel line 1/, $stmt;
    }
};

subtest 'the dimension error names the array' => sub {
    like dies { run_double('$o->[$i] = $o->[0][0][0][0];') },
        qr/arrays deeper than 3 dimensions are not supported \(\$o\) at kernel line 1/;
};

done_testing;
