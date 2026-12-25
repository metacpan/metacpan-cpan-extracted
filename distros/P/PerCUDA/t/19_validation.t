use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest;
use PerCUDA;
use B ();

# What nested arrays are accepted and how they are converted, on both engines
# alike: shapes are validated with the same messages (reported at the caller),
# doubles are numbers as the GPU stores them, and the arrays of a run never
# alias each other.

my $copy1 = 'my ($i) = thread_index(); $b->[$i] = $a->[$i];';
my $copy2 = 'my ($i, $j) = thread_index(); $b->[$i][$j] = $a->[$i][$j];';
my $copy3 = 'my ($i, $j, $k) = thread_index(); $b->[$i][$j][$k] = $a->[$i][$j][$k];';
my $cycle = 'my ($i) = thread_index(); my $v = $a->[$i]; $c->[($i + 1) % 5] = $v + 1;';

# Numbers as text with every digit, to tell 2**53 + 1 from 2**53.
sub num {
    return map { sprintf '%.17g', $_ } @_;
}

my $here   = quotemeta __FILE__;
my $nested = 'a nested array can have at most 3 dimensions';

# Messages are the driver's, so that the engines agree (see PerCUDA::Data::convert_array).
my @shape_errors = (
    [ 'ragged rows',            1, [ [ 1, 2 ], [3] ],      qr/argument 'a': Row \[1\] has 1 elements, expected 2/ ],
    [ 'a longer row',           1, [ [1],      [ 3, 4 ] ], qr/argument 'a': Row \[1\] has 2 elements, expected 1/ ],
    [ 'a row that is a number', 1, [ [ 1, 2 ], 3 ],        qr/argument 'a': Element \[1\] is not an array reference/ ],
    [ 'a 1-D array for 2-D',    1, [ 1,        2 ],        qr/argument 'a': Element \[0\] is not an array reference/ ],
    [
        'a reference as a number',
        1,
        [ [ 1, [2] ], [ 3, 4 ] ],
        qr/argument 'a': Element \[0\]\[1\] is a reference, not a number/
    ],
    [ 'an empty row in the middle', 1, [ [ 1, 2 ], [] ],  qr/argument 'a': Row \[1\] has 0 elements, expected 2/ ],
    [ 'an empty first row',         1, [ [],       [1] ], qr/argument 'a': Row \[1\] has 1 elements, expected 0/ ],
    [
        'rank 3 ragged deep',
        2,
        [ [ [ 1, 2 ], [ 3, 2 ] ], [ [ 1, 2 ], [3] ] ],
        qr/argument 'a': Row \[1\]\[1\] has 1 elements, expected 2/
    ],
    [
        'rank 3 ragged',
        2,
        [ [ [ 1, 2 ], [ 3, 2 ] ], [ [ 1, 2 ] ] ],
        qr/argument 'a': Row \[1\] has 1 elements, expected 2/
    ],
    [
        'rank 3 non-array',
        2,
        [ [ [ 1, 2 ], [ 3, 2 ] ], [ [ 1, 2 ], 5 ] ],
        qr/argument 'a': Element \[1\]\[1\] is not an array reference/
    ],
);

for my $engine (both_engines()) {
    subtest "$engine: shapes" => sub {
        my @rank = (
            PerCUDA->new(engine => $engine, source => $copy1, argument => [ a => 'int', b => 'int' ]),
            PerCUDA->new(engine => $engine, source => $copy2, argument => [ a => 'int', b => 'int' ]),
            PerCUDA->new(engine => $engine, source => $copy3, argument => [ a => 'int', b => 'int' ]),
        );
        my $pc = PerCUDA->context(engine => $engine);

        for my $case (@shape_errors) {
            my ($name, $kind, $data, $message) = @$case;

            # $kind 1: a 2-D array argument, 2: a 3-D one
            my $r   = $rank[$kind];
            my $err = dies { $r->run($data, [ [ [ 0, 0 ], [ 0, 0 ] ], [ [ 0, 0 ], [ 0, 0 ] ] ]) };
            like $err, $message,                  "run: $name";
            like $err, qr/ at $here line \d+\.$/, "run: $name is reported at the caller";
        }
        my $r1 = $rank[0];
        like dies { $r1->run([ [1] ], [0]) }, qr/argument 'a': Element \[0\] is a reference, not a number/,
            'a 2-D array for a 1-D argument';
        like dies { $r1->run([ 1, [2] ], [ 0, 0 ]) }, qr/argument 'a': Element \[1\] is a reference, not a number/,
            'a reference among the numbers';

        like dies { $pc->array([ [ 1, 2 ], [3] ], type => 'int') },
            qr/array data: Row \[1\] has 1 elements, expected 2 at $here/,
            'array: ragged rows';
        like dies { $pc->array([ [ 1, 2 ], 3 ], type => 'int') },
            qr/array data: Element \[1\] is not an array reference at $here/,
            'array: a row that is a number';
        like dies { $pc->array([ [ [ [1] ] ] ], type => 'int') }, qr/PerCUDA: $nested at $here/, 'array: rank 4';
        like dies { $pc->array(dims => [ 2, 2 ], type => 'int')->set([ [ 1, 2 ], [3] ]) },
            qr/set data: Row \[1\] has 1 elements, expected 2 at $here/, 'set: ragged rows';
        like dies { $pc->array(dims => [1], type => 'int')->set([ [ [ [1] ] ] ]) }, qr/PerCUDA: $nested at $here/,
            'set: rank 4';
        like dies { $pc->array([1], type => 'int')->get(into => 5) },
            qr/PerCUDA: into must be a nested array reference or an ndarray of the matching type at $here/,
            'get: into is not an array';
        like dies { $pc->array([1], type => 'int')->get(into => {}) }, qr/PerCUDA: into must be .* at $here/,
            'get: into is a hash';

        # nothing was changed by the failed calls
        my $good = [ [ 1, 2 ], [ 3, 4 ] ];
        is scalar $rank[1]->run($good, [ [ 0, 0 ], [ 0, 0 ] ]), $good, 'a valid run after the errors';
    };

    subtest "$engine: empty outputs" => sub {
        my $r  = PerCUDA->new(engine => $engine, source => $copy2, argument => [ a => 'int', b => 'int' ]);
        my $in = [ [ 1, 2 ], [ 3, 4 ] ];
        is scalar $r->run($in, [ [], [] ]), $in, 'rows without elements: an empty array, filled to the grid shape';
        is scalar $r->run($in, [ [] ]),     $in, 'one empty row is empty too';
        is scalar $r->run($in, []),         $in, 'an empty array';
        my $out = [ [], [] ];
        is scalar $r->run($in, $out),                      $in,                    'the result of an empty array';
        is $out,                                           $in,                    'is stored in the array passed';
        is scalar $r->run([ [] ], [ [ 5, 5 ], [ 5, 5 ] ]), [ [ 0, 0 ], [ 0, 0 ] ], 'an empty input reads zeros';
    };

    subtest "$engine: doubles are numbers" => sub {
        my $r = PerCUDA->new(
            engine   => $engine,
            source   => $copy1,
            argument => [ a => 'double', b => 'double' ],
            returns  => [ 'a', 'b' ]
        );
        my @text = ('1.50', undef, ' 7', '1e3', '9007199254740993', '-0.25');
        my ($ra, $rb) = $r->run([@text], [ (0) x @text ]);
        my @want = num(1.5, 0, 7, 1000, 9007199254740992, -0.25);
        is [ num(@$ra) ], \@want, 'the input is read as numbers (and returned as such)';
        is [ num(@$rb) ], \@want, 'and copied as numbers';
        ok !(grep { B::svref_2object(\$_)->FLAGS & B::SVp_POK } @$rb), 'the copy holds numbers, not strings';

        my $pc = PerCUDA->context(engine => $engine);
        my $d  = $pc->array([@text], type => 'double');
        is [ num(@{ $d->get }) ], \@want, 'array() converts text';
        $d->set([ reverse @text ]);
        is [ num(@{ $d->get }) ],               [ reverse @want ],      'set() converts text';
        is [ num(@{ $d->fill('2.50')->get }) ], [ num((2.5) x @text) ], 'fill() stores a number';

        my $ones = $pc->array([ '7', undef ], type => 'double');
        is [ num(@{ $ones->get }) ], [ 7, 0 ], 'undef is 0';

        # text that is not a number is refused, as the driver does
        for my $bad ('abc', '12x', '0x10', '') {
            my $message =
                qr/\APerCUDA: argument 'a': Invalid f64 element \[1\]: \Q$bad\E \(not a number\) at \Q${\__FILE__}/;
            like dies { $r->run([ 1, $bad ], [ 0, 0 ]) }, $message, "run refuses '$bad'";
            like dies { $pc->array([ 1, $bad ], type => 'double') },
                qr/\APerCUDA: array data: Invalid f64 element \[1\]: \Q$bad\E \(not a number\) at \Q${\__FILE__}/,
                "array() refuses '$bad'";
            like dies { $ones->set([ 1, $bad ]) }, qr/\APerCUDA: set data: Invalid f64 element \[1\]/,
                "set() refuses '$bad'";
        }
        like dies { $pc->array([ [ 1, 2 ], [ 3, 'x' ] ], type => 'float') },
            qr/Invalid f32 element \[1\]\[1\]: x \(not a number\)/, 'the path of a nested element';
    };

    for my $mode ('compat', 'fast') {
        for my $type (qw(int float double)) {
            subtest "$engine: $type, one array passed twice (mode $mode)" => sub {
                my $r = PerCUDA->new(
                    engine   => $engine,
                    mode     => $mode,
                    source   => $cycle,
                    argument => [ a => $type, c => $type ]
                );
                my $x = [ 0, 10, 20, 30, 40 ];
                $r->run($x, $x);
                is [ num(@$x) ], [ 41, 1, 11, 21, 31 ], 'the kernel does not read what it writes';

                my $y = [ 0, 10, 20, 30, 40 ];
                my $w = $r->run($y, [ 0, 0, 0, 0, 0 ]);
                is [ num(@$w) ], [ 41, 1,  11, 21, 31 ], 'the same result with separate arrays';
                is $y,           [ 0,  10, 20, 30, 40 ], 'the input is not touched';
            };
        }
    }
}

done_testing;
