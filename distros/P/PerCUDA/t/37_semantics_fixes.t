use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest;
use PerCUDA;

my sub runner ($engine, $source, %args) {
    return PerCUDA->new(
        engine   => $engine,
        size     => 'o',
        argument => [ a => 'int', o => 'int' ],
        returns  => ['o'],
        source   => 'my $i = thread_index(); ' . $source,
        %args,
    );
}

subtest 'an expression may not change a variable it uses elsewhere' => sub {
    for my $source (
        '$o->[$i] = $x + $x++;',
        '$o->[$i] = $x + ($x = 7);',
        '$o->[$i] = ($x += 2) * ($x -= 1);',
        '$x = ($x = 5) + $x;',
        '$o->[$o->[0]] = $o->[0] = 1;',
        '$x += $x++;',
        '$o->[$i] = atan2($x++, $x);',
        '$o->[$i] = $a->[$i]++ + $a->[0];',
        '$o->[$x++] = $x;',
        'my $y = $x-- - $x;',
        'if ($x++ > $x) { $o->[$i] = 1 }',
        'for my $k ($x++ .. $x) { $o->[$i] = $k }',
        )
    {
        like dies { runner('perl', "my \$x = 3; $source") },
            qr/\$[xao] is changed and used again in the same expression/, $source;
    }
    for my $engine (both_engines) {
        for my $case (
            [ '$x = $x + 1; $o->[$i] = $x;',                        4 ],
            [ '$x += $x; $o->[$i] = $x;',                           6 ],
            [ '$o->[$i] = $x++;',                                   3 ],
            [ '$o->[$i] = $x++ && $x;',                             4 ],
            [ '$o->[$i] = ($x = $a->[$i]) ? $x : 0;',               2 ],
            [ '$o->[$i] = $x > 2 ? ($x = 8) : $x;',                 8 ],
            [ '$o->[$i] = $a->[$i]; $o->[$i] = $o->[$i] * 2 + $x;', 7 ],
            [ '$x = $x++; $o->[$i] = $x;',                          3 ],
            [ '$o->[$i] = $o->[0] = $a->[$i] + $x;',                5 ],
            [ '$o->[$i] = $a->[$i] = 4;',                           4 ],
            [ '$o->[$i] = 1; $o->[$i] = $o->[$i]++;',               1 ],
            [ '$o->[$i] = 1; $o->[$i] = ++$o->[$i] + 1;',           3 ],
            )
        {
            my ($source, $want) = @$case;
            for my $check (0, 1) {
                is scalar runner($engine, "my \$x = 3; $source", check => $check)->run([ 2, 2 ], [ 0, 0 ]),
                    [ $want, $want ], "$engine check $check: $source";
            }
        }
    }
};

subtest '?: binds tighter than assignment on its right' => sub {
    like dies { runner('perl', 'my $p = 1; my $q = 2; $a->[$i] > 0 ? $p : $q = 9; $o->[$i] = $p;') },
        qr/assignment to \?: is not supported/, 'assigning to ?: is rejected';
    for my $engine (both_engines) {
        my $r = runner($engine, 'my $p = 1; $o->[$i] = $a->[$i] > 0 ? ($p = 4) : 7; $o->[$i] += $p * 10;');
        is scalar $r->run([ 1, -1 ], [ 0, 0 ]), [ 44, 17 ], "$engine: assignment in parentheses";
        $r = runner($engine, 'my $p = 1; $a->[$i] > 0 ? $p = 4 : 0; $o->[$i] = $p;');
        is scalar $r->run([ 1, -1 ], [ 0, 0 ]), [ 4, 1 ], "$engine: assignment in the middle";
    }
};

subtest 'a for loop whose limit uses its own variable' => sub {
    for my $engine (both_engines) {
        my $r = runner($engine,
            'my $s = 0; for (my $k = 1; $k < $k * 2 + $a->[$i]; $k++) { $s += 1; last if $s > 5; } $o->[$i] = $s;');
        is scalar $r->run([ 3, -3 ], [ 0, 0 ]), [ 6, 0 ], $engine;
    }
};

subtest 'an unused argument with a local of the same name' => sub {
    for my $engine (both_engines) {
        my $r = runner($engine, 'my $a = 5; $o->[$i] = $a;');
        is $r->{analyzer}->args->[0]{kind}, 'unused', "$engine: kind";
        is scalar $r->run([ 1, 2 ], [ 0, 0 ]), [ 5, 5 ], "$engine: an array is accepted";
        is scalar $r->run(undef,    [ 0, 0 ]), [ 5, 5 ], "$engine: so is undef";
    }
};

subtest 'device arrays of every mode hold what the GPU stores' => sub {
    my @values = (0.1, 1 / 3, 16777217);
    my @want   = map { unpack 'f', pack 'f', $_ } @values;
    for my $engine (both_engines) {
        for my $mode (qw(fast compat exact)) {
            my $owner = PerCUDA->new(
                engine   => $engine,
                mode     => $mode,
                argument => [ o => 'float' ],
                source   => 'my $i = thread_index();',
                size     => 'o'
            );
            my $array = $owner->array([@values], type => 'float');
            is $array->get, \@want, "$engine $mode: array";
            $array->set([@values]);
            is $array->get, \@want, "$engine $mode: set";
            $array->fill(0.1);
            is $array->get, [ ($want[0]) x 3 ], "$engine $mode: fill";
            $array->set([@values]);
            my $read = PerCUDA->new(
                engine   => $engine,
                size     => 'o',
                argument => [ a => 'float', o => 'double' ],
                returns  => ['o'],
                source   => 'my $i = thread_index(); $o->[$i] = $a->[$i];',
            );
            is scalar $read->run($array, [ 0, 0, 0 ]), \@want, "$engine $mode: read by a compat kernel";
        }
    }
};

subtest '% of float operands as on the GPU in every mode' => sub {

    # perl's own % keeps a fraction of an operand beyond 2**64 (fmod): it
    # died as a divisor (5 % 0.5) and perl_processes workers truncated it
    my $nan = 9**9**9 / 9**9**9;
    my @a   = (1.5,   7, 2.25,  9, 1.75,  0, -5.5,  1e10, $nan, 5, -1e19, 2.5);
    my @b   = (1e300, 3, 1e300, 2, 1e300, 5, 1e300, 1e12, 5, $nan, 7, -9**9**9);
    my $want =
        [ [ 0, 0, -1, 0, 0, 1, 7, -1410065407, 1, 1, -5, -1 ], [ 0, 0, 0, 0, 0, 0, 5, -1410065402, 0, 0, 0, 0 ], ];
    for my $engine (both_engines) {
        for my $mode (qw(fast compat exact)) {
            for my $jobs (1, 3) {
                my $r = PerCUDA->new(
                    engine         => $engine,
                    mode           => $mode,
                    perl_processes => $jobs,
                    size           => 'o',
                    argument       => [ a => 'double', b => 'double', o => 'int', m => 'int' ],
                    returns        => [qw(o m)],
                    source         =>
                        'my $i = thread_index(); my $v = 1 - ($a->[$i] % $b->[$i]); $o->[$i] = $v; $m->[$i] = 5 % $v;',
                );
                is [ $r->run(\@a, \@b, [ (0) x @a ], [ (0) x @a ]) ], $want, "$engine $mode perl_processes $jobs";
            }
        }
    }
};

done_testing;
