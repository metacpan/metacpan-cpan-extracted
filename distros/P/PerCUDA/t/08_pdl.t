use v5.40;
use Test2::V0 '!float';    # PDL exports float (the type)
use lib 't/lib';
use PerCUDATest;
use PerCUDA;

use Test2::Require::Module qw(PDL);
use PDL;

my %args = (
    size     => 'c',
    argument => [ a => 'f', b => 'f', c => 'f', n => 'i' ],
    returns  => ['c'],
    source   =>
        'my ($x, $y) = thread_index(); my $s = 0.0; for (my $k = 0; $k < $n; $k++) { $s += $a->[$x][$k] * $b->[$k][$y]; } $c->[$x][$y] = $s;',
);

my $nested_a = [
    map {
        my $i = $_;
        [ map { ($i * 3 + $_) % 7 - 3 } 0 .. 4 ]
    } 0 .. 3
];    # 4 x 5
my $nested_b = [
    map {
        my $i = $_;
        [ map { ($i + $_ * 2) % 5 - 2 } 0 .. 5 ]
    } 0 .. 4
];    # 5 x 6
my $nested_c = [ map { [ (0) x 6 ] } 1 .. 4 ];
my $expected = PerCUDA->new(%args, engine => 'perl')->run($nested_a, $nested_b, $nested_c, 5);    # 4 x 6

for my $engine (ndarray_engines()) {
    subtest $engine => sub {
        my $r = PerCUDA->new(%args, engine => $engine);
        my ($a, $b) = map { pdl(float, $_) } $nested_a, $nested_b;
        is [ $a->dims ], [ 5, 4 ], 'an ndarray lists the innermost dimension first';

        my $c      = zeroes(float, 6, 4);
        my $result = $r->run($a, $b, $c, 5);
        ref_is $result, $c, 'the ndarray passed for the result is returned';
        is [ $c->dims ], [ 6, 4 ],  'its dimensions are the reverse of the grid';
        is $c->unpdl,    $expected, 'ndarrays in, ndarray out';

        my $out = [ map { [ (0) x 6 ] } 1 .. 4 ];
        is scalar $r->run($a, $nested_b, $out, 5), $expected, 'mixed: ndarray and nested array in, nested array out';
        is scalar($r->run($nested_a, $nested_b, zeroes(float, 6, 4), 5))->unpdl, $expected,
            'nested arrays in, ndarray out';

        my $double_a = pdl(double, $nested_a);
        is scalar($r->run($double_a, $b, zeroes(float, 6, 4), 5))->unpdl, $expected,
            'an input ndarray of another type is converted';
        is [ $double_a->dims ], [ 5, 4 ], 'and left unchanged';

        my $double_c = zeroes(double, 6, 4);
        $r->run($a, $b, $double_c, 5);
        is $double_c->unpdl,     $expected, 'a result ndarray of another type receives the values converted';
        is $double_c->type . '', 'double',  'and keeps its type';
        like dies { $r->run($a->flat, $b, zeroes(float, 6, 4), 5) }, qr/ndarray 'a' must have 2 dimensions/,
            'rank is checked';
    };
}

subtest 'empty ndarray for the result' => sub {
    for my $engine (ndarray_engines()) {
        my $r = PerCUDA->new(
            engine   => $engine,
            argument => [ in => 'd', out => 'd' ],
            returns  => ['out'],
            source   => 'my $x = thread_index(); $out->[$x] = $in->[$x] / 2;',
        );
        my $out = zeroes(double, 0);
        $r->run(sequence(double, 4), $out);
        is $out->unpdl, [ 0, 0.5, 1, 1.5 ], "$engine: reshaped to the size argument and filled";
    }
};

subtest 'device arrays from and to ndarrays' => sub {
    for my $engine (ndarray_engines()) {
        my $r = PerCUDA->new(
            engine   => $engine,
            argument => [ in => 'f', out => 'f' ],
            returns  => ['out'],
            source   => 'my ($x, $y) = thread_index(); $out->[$x][$y] = $in->[$x][$y] * 2;',
        );
        my $in  = $r->array(sequence(float, 3, 2), type => 'f');
        my $out = $r->array(type => 'f', dims => [ 2, 3 ]);
        is $in->dims, [ 2, 3 ], "$engine: dims of an ndarray, outermost first";
        $r->run($in, $out);
        my $nd = zeroes(float, 0);
        $out->get(into => $nd);
        is [ $nd->dims ], [ 3, 2 ], "$engine: get(into => \$ndarray) reshapes it";
        is $nd->unpdl, [ [ 0, 2, 4 ], [ 6, 8, 10 ] ], "$engine: and fills it";
    }
};

subtest 'set a device array from an ndarray' => sub {
    for my $engine (ndarray_engines()) {
        my $a = PerCUDA->context(engine => $engine)->array(type => 'f', dims => [ 2, 3 ]);
        is $a->set(sequence(float, 3, 2))->get, [ [ 0, 1, 2 ], [ 3, 4, 5 ] ], "$engine: an ndarray of the type";
        is $a->set(sequence(double, 3, 2) + 0.1)->get, [
            map {
                [ map { unpack 'f', pack 'f', $_ + 0.1 } @$_ ]
            } [ 0, 1, 2 ],
            [ 3, 4, 5 ]
            ],
            "$engine: an ndarray of another type is converted";
        like dies { $a->set(sequence(float, 2, 3)) }, qr/set needs an array of dims \[2 3\], not \[3 2\]/,
            "$engine: the dims are checked (outermost first)";
    }
};

subtest 'size argument as an ndarray' => sub {
    for my $engine (ndarray_engines()) {
        my $r = PerCUDA->new(
            engine   => $engine,
            size     => 'grid',
            argument => [ grid => 'i', out => 'i' ],
            returns  => ['out'],
            source   => 'my ($x, $y) = thread_index(); $out->[$x][$y] = $x * 10 + $y + $grid->[$x][$y];',
        );
        my $grid = ones(long, 3, 2);
        is $r->run($grid, [])->[1], [ 11, 12, 13 ], "$engine: grid shape from ->dims (3, 2)";
    }
};

subtest 'an array made from an ndarray keeps its type' => sub {
    my $pc = PerCUDA->context(engine => 'perl');
    is $pc->array(sequence(long,   3))->type, 'int',    'long';
    is $pc->array(sequence(double, 3))->type, 'double', 'double';
    is $pc->array(sequence(byte,   3))->type, 'int',    'another integer type: int';
    is $pc->array(sequence(indx,   3))->type, 'int',    'indx';
};

subtest 'written ndarrays are the default returns' => sub {
    for my $engine (ndarray_engines()) {
        my $r = PerCUDA->new(
            engine   => $engine,
            argument => [ a => 'f', out => 'f' ],
            source   => 'my $x = thread_index(); $out->[$x] = $a->[$x] * 2;',
        );
        my $out = zeroes(float, 3);
        $r->run(a => pdl([ 1, 2, 3 ]), out => $out);
        is [ $out->list ], [ 2, 4, 6 ], "$engine: filled in place";
        my $double = pdl([ 1, 2, 3 ]);    # double, as PDL makes it by default
        $r->run(a => $double, out => $double);
        is [ $double->list ], [ 2, 4, 6 ], "$engine: a double ndarray is updated in place, converted";
    }
};

# An int array made from an ndarray of another type takes PDL's own
# conversion (its C cast, which cuts fractions), on both engines. Values
# outside the int range are PDL's business and are not tried.
subtest 'ndarrays of another type for an int array' => sub {
    for my $engine (ndarray_engines()) {
        my $pc = PerCUDA->new(
            engine   => $engine,
            argument => [ a => 'i', out => 'i' ],
            source   => 'my $x = thread_index(); $out->[$x] = $a->[$x];',
        );
        my $context = PerCUDA->context(engine => $engine);
        my @values  = (1.7, -2.7, 0.5, -0.5, 2e9,        -2e9,        7);
        my @want    = (1,   -2,   0,    0,   2000000000, -2000000000, 7);
        for my $type (double, float) {
            my $ndarray = pdl($type, [@values]);
            my $name    = "$engine: $type";
            is $pc->run($ndarray, zeroes(long, scalar @values))->unpdl,                        \@want, "$name: run";
            is $context->array($ndarray, type => 'int')->get,                                  \@want, "$name: array()";
            is $context->array(dims => [ scalar @values ], type => 'int')->set($ndarray)->get, \@want, "$name: set()";
        }
        my $byte = pdl(byte, [ 1, 200, 255 ]);
        is $pc->run($byte, zeroes(long, 3))->unpdl, [ 1, 200, 255 ], "$engine: byte";
    }
};

done_testing;
