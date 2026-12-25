use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest;
use PerCUDA;

my $grid = [ [ 1, 2, 3 ], [ 4, 5, 6 ] ];    # 2 x 3

my sub runner ($engine, $source, %args) {
    return PerCUDA->new(
        engine   => $engine,
        check    => 1,
        size     => 'in',
        argument => [ in => 'f', out => 'f' ],
        returns  => ['out'],
        source   => $source,
        %args,
    );
}

my @bad = (
    [
        'read past the end of dimension 0',
        'my ($x, $y) = thread_index(); $out->[$x][$y] = $in->[$x + 1][$y];',
        qr/\$in, dimension 0, index 2 is not in 0 \.\. 1 \(thread \$x=1, \$y=\d\)/
    ],
    [
        'read before the start of dimension 1',
        'my ($x, $y) = thread_index(); $out->[$x][$y] = $in->[$x][$y - 1];',
        qr/\$in, dimension 1, index -1 is not in 0 \.\. 2 \(thread \$x=\d, \$y=0\)/
    ],
    [
        'write out of range',
        'my ($x, $y) = thread_index(); $out->[$x][$y + 1] = 1.0;',
        qr/\$out, dimension 1, index 3 is not in 0 \.\. 2/
    ],
    [
        'read and write with +=',
        'my ($x, $y) = thread_index(); $out->[$x + 2][$y] += 1.0;',
        qr/\$out, dimension 0, index [23] is not in 0 \.\. 1/
    ],
    [
        'a float index beyond the int range saturates, as percuda_f2i does',
        'my ($x, $y) = thread_index(); my $f = $in->[$x][$y] * 1.0e10; $out->[$x][$y] = $in->[$x][$f];',
        qr/\$in, dimension 1, index 2147483647 is not in 0 \.\. 2/
    ],
    [
        'an infinite float index saturates',
        'my ($x, $y) = thread_index(); my $f = -$in->[$x][$y] * 1.0e30 * 1.0e30; $out->[$x][$y] = $in->[$f][$y];',
        qr/\$in, dimension 0, index -2147483648 is not in 0 \.\. 1/
    ],
    [
        'line number of a later line',
        "my (\$x, \$y) = thread_index(); my \$s = 0.0;\nfor my \$i (0 .. 3) {\n    \$s += \$in->[\$x][\$i];\n}\n\$out->[\$x][\$y] = \$s;",
        qr/at kernel line 3: \$in, dimension 1, index 3 is not in 0 \.\. 2/
    ],
);

for my $engine (both_engines()) {
    subtest $engine => sub {
        for my $case (@bad) {
            my ($name, $source, $re) = @$case;
            like dies { runner($engine, $source)->run($grid, []) }, $re, $name;
        }
        is scalar runner($engine, 'my ($x, $y) = thread_index(); $out->[$x][$y] = $in->[$x][$y] * 2;')->run($grid, []),
            [ [ 2, 4, 6 ], [ 8, 10, 12 ] ],
            'in range: no error';
        is
            scalar runner($engine, 'my ($x, $y) = thread_index(); $out->[$x][$y] = $in->[$x * 0.5][$y - 0.5];')
            ->run($grid, []),
            [ [ 1, 1, 2 ], [ 1, 1, 2 ] ], 'indices are truncated toward zero first, as in C (-0.5 is 0)';
        my $stencil = <<'K';
my ($x, $y) = thread_index();
my ($size_x, $size_y) = grid_size();
my $s = $in->[$x][$y];
$s += $in->[$x - 1][$y] if $x > 0;
$s += $in->[$x + 1][$y] if $x < $size_x - 1;
$s += $in->[$x][$y - 1] if $y > 0;
$s += $in->[$x][$y + 1] if $y < $size_y - 1;
$out->[$x][$y] = $s;
K
        is scalar runner($engine, $stencil)->run($grid, []), [ [ 7, 11, 11 ], [ 10, 17, 14 ] ],
            'guarded stencil: no error';

        my $r   = runner($engine, 'my ($x, $y) = thread_index(); $out->[$x][$y] = $in->[$x][$y + 1];');
        my $dev = $r->array($grid, type => 'f');
        like dies { $r->run($dev, []) }, qr/\$in, dimension 1, index 3/, 'device arrays are checked';

        my $cube = runner($engine,
                  'my ($x, $y, $z) = thread_index(); my ($size_x, $size_y, $size_z) = grid_size();'
                . ' $out->[$x][$y][$z] = $in->[$x][$y][$z + $size_z];');
        like dies { $cube->run([ [ [ 1, 2 ] ] ], []) },
            qr/\$in, dimension 2, index 2 is not in 0 \.\. 1 \(thread \$x=0, \$y=0, \$z=0\)/,
            '3 dimensions';
    };
}

# The edge of each dimension: the last valid index (n - 1, and 0) is read, the
# next one (n, and -1) dies naming that dimension, for ranks 1 to 3. The
# expected values come from a plain loop over the data.
subtest 'edges of every dimension' => sub {
    for my $engine (both_engines()) {
        for my $dims ([5], [ 2, 3 ], [ 2, 3, 4 ]) {
            my $rank = @$dims;
            my @v    = map { "\$v$_" } 0 .. $rank - 1;
            my @n    = map { "\$n$_" } 0 .. $rank - 1;
            my $head = 'my (' . join(', ', @v) . ') = thread_index(); my (' . join(', ', @n) . ') = grid_size();';
            my $data;
            my $fill = sub ($fill, @at) {
                return @at == $rank
                    ? 1 + join('', map { $_ } @at)
                    : [ map { $fill->($fill, @at, $_) } 0 .. $dims->[@at] - 1 ];
            };
            $data = $fill->($fill);
            for my $axis (0 .. $rank - 1) {
                my $access = sub ($index) {
                    '$in->' . join '', map { '[' . ($_ == $axis ? $index : $v[$_]) . ']' } 0 .. $rank - 1;
                };
                my $store = '$out->' . join '', map { "[$_]" } @v;
                my $label = "$engine, rank $rank, dimension $axis";
                my $n     = $dims->[$axis];

                for my $case ([ $n - 1, $n - 1 ], [ 0, 0 ]) {
                    my ($index, $expected_index) = @$case;
                    my $source = "$head $store = " . $access->($index == 0 ? '0' : "$n[$axis] - 1") . ';';
                    my $got    = scalar runner($engine, $source, size => 'in')->run($data, []);
                    my $walk;
                    $walk = sub ($node, @at) {
                        return ref $node ? [ map { $walk->($node->[$_], @at, $_) } 0 .. $#$node ] : do {
                            my @from = @at;
                            $from[$axis] = $expected_index;
                            my $x = $data;
                            $x = $x->[$_] for @from;
                            $x;
                        };
                    };
                    is $got, $walk->($data), "$label: index $index is valid";
                }
                for my $case ([ $n, "$n[$axis]" ], [ -1, "$n[$axis] - $n[$axis] - 1" ]) {
                    my ($index, $code) = @$case;
                    my $source = "$head $store = " . $access->($code) . ';';
                    like dies { runner($engine, $source, size => 'in')->run($data, []) },
                        qr/\$in, dimension $axis, index $index is not in 0 \.\. @{[ $n - 1 ]}\b/,
                        "$label: index $index dies";
                }
            }
        }
    }
};

subtest 'float, nan and wrapping indices' => sub {
    for my $engine (both_engines()) {
        my $source = sub ($index) {
            "my (\$x, \$y) = thread_index(); my \$z = \$in->[\$x][\$y] - \$in->[\$x][\$y]; my \$nan = \$z / \$z;"
                . " my \$big = 2147483647; my \$wrap = \$big; \$wrap += 2147483647; \$wrap += 3;"
                . " \$out->[\$x][\$y] = \$in->[\$x][$index];";
        };
        my %ok = (
            '2.9999 truncates to 2'            => [ '2.9999',  [ [ 3, 3, 3 ], [ 6, 6, 6 ] ] ],
            'nan is saturated to 0, as a cast' => [ '$nan',    [ [ 1, 1, 1 ], [ 4, 4, 4 ] ] ],
            'an int index wraps around to 1'   => [ '$wrap',   [ [ 2, 2, 2 ], [ 5, 5, 5 ] ] ],
            '-0.9999 truncates to 0'           => [ '-0.9999', [ [ 1, 1, 1 ], [ 4, 4, 4 ] ] ],
        );
        for my $name (sort keys %ok) {
            my ($index, $expected) = @{ $ok{$name} };
            is scalar runner($engine, $source->($index))->run($grid, []), $expected, "$engine: $name";
        }
        my %bad = (
            '3.0001 truncates to 3'                => [ '3.0001',         3 ],
            '-1.0001 truncates to -1'              => [ '-1.0001',       -1 ],
            'an int index wraps around to INT_MIN' => [ '$big + 1 + $y', -2147483648 ],
        );
        for my $name (sort keys %bad) {
            my ($index, $shown) = @{ $bad{$name} };
            like dies { runner($engine, $source->($index))->run($grid, []) },
                qr/\$in, dimension 1, index $shown is not in 0 \.\. 2/, "$engine: $name";
        }
    }
};

subtest 'a grid without threads has nothing to check' => sub {
    for my $size ([ 0, 3 ], [ 3, 0 ], [ 0, 0 ]) {
        my $r = runner('perl', 'my ($x, $y) = thread_index(); $out->[$x][$y] = $in->[$x + 9][$y + 9];', size => $size,);
        my $out = [];
        is scalar $r->run([], $out), [ (map { [] } 1 .. $size->[0]) ], "perl: size @$size";
    }
};

subtest 'check with perl_processes' => sub {
    my $double = 'my ($x, $y) = thread_index(); $out->[$x][$y] = $in->[$x][$y] * 2;';
    for my $processes (1, 2, 3, 'max') {
        is scalar runner('perl', $double, perl_processes => $processes)->run($grid, []), [ [ 2, 4, 6 ], [ 8, 10, 12 ] ],
            "perl_processes $processes: no error";
    }

    # the failing thread is in a later row, so a worker other than the first reports it
    like dies {
        runner('perl', 'my ($x, $y) = thread_index(); $out->[$x][$y] = $in->[$x][$y + $x];', perl_processes => 2)
            ->run($grid, [])
    }, qr/\$in, dimension 1, index 3 is not in 0 \.\. 2 \(thread \$x=1, \$y=2\)/, 'a later row, in a worker';

    # arrays the analysis proves covered are not uploaded, but still checked
    my $wide = [ [ 9, 9, 9 ], [ 9, 9, 9 ] ];
    my $r    = runner('perl', $double, perl_processes => 2);
    is scalar $r->run($grid, $wide), [ [ 2, 4, 6 ], [ 8, 10, 12 ] ], 'a prefilled covered array';
    for my $processes (1, 2) {
        like dies {
            runner(
                'perl',
                'my ($x, $y) = thread_index(); $out->[$x][$y + 1] = $in->[$x][$y];',
                perl_processes => $processes
            )->run($grid, [ [ 9, 9, 9 ], [ 9, 9, 9 ] ])
        }, qr/\$out, dimension 1, index 3 is not in 0 \.\. 2/, "a prefilled array written out of range ($processes)";
    }
};

subtest 'the serial perl engine reports the first failing thread in its order' => sub {

    # (0, 2) comes before (1, 0): x is the outer loop and y the inner one
    my $source = 'my ($x, $y) = thread_index(); my $i = $x; $i += 5 if ($x == 0 && $y == 2) || ($x == 1 && $y == 0);'
        . ' $out->[$x][$y] = $in->[$i][$y];';
    like dies { runner('perl', $source)->run($grid, []) }, qr/dimension 0, index 5 .*\(thread \$x=0, \$y=2\)/,
        'first thread in the order of the loops';
    like dies { runner('perl', $source, perl_processes => 2)->run($grid, []) },
        qr/dimension 0, index 5 .*\(thread \$x=[01], \$y=[02]\)/, 'a worker reports one of them';

    # two indices out of range in one access: the first dimension
    like dies {
        runner('perl', 'my ($x, $y) = thread_index(); $out->[$x][$y] = $in->[$x + 5][$y + 7];')->run($grid, [])
    }, qr/dimension 0, index 5 /, 'the first dimension of one access';
};

like dies {
    runner('perl', 'my ($x, $y) = thread_index(); $out->[$x][$y] = $in->[$x + 1][$y];', perl_processes => 2)
        ->run($grid, [])
}, qr/index out of range/, 'perl_processes: errors of worker processes are reported';

like dies { runner('perl', 'my ($x, $y) = thread_index(); $out->[$x][$y] = $in->[$x + 1][$y];')->run($grid, []) },
    qr/at \Q${\__FILE__}\E line \d+/,
    'the error points at the caller of run';

my $plain = PerCUDA->new(
    engine   => 'perl',
    argument => [ in => 'f', out => 'f' ],
    returns  => ['out'],
    source   => 'my $x = thread_index(); $out->[$x] = $in->[$x];'
);
unlike $plain->cuda_source, qr/percuda_at|percuda_err/, 'without check, the generated code has no checks';
unlike $plain->perl_source, qr/Runtime::at/,            'nor the perl code';

done_testing;
