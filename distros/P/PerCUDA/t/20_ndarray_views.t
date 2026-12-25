use v5.40;
use Test2::V0 '!float';    # PDL exports float (the type)
use lib 't/lib';
use PerCUDATest;
use PerCUDA;

use Test2::Require::Module qw(PDL);
use PDL;

# ndarrays on both engines: results written into views reach the parent, a
# floating point ndarray gives an int argument the documented low 32 bits,
# and PDL bad values are refused.

my $here = quotemeta __FILE__;
my $plus = 'my ($i) = thread_index(); $c->[$i] = $a->[$i] + 1;';

for my $engine (ndarray_engines()) {
    subtest "$engine: views" => sub {
        for my $type (qw(int float double)) {
            my $r    = PerCUDA->new(engine => $engine, source => $plus, argument => [ a => $type, c => $type ]);
            my $pdl  = { int => long, float => float, double => double }->{$type};
            my $big  = zeroes($pdl, 8);
            my $view = $big->slice('2:4');
            my $got  = $r->run(sequence($pdl, 3), $view);
            ref_is $got, $view, "$type: the view is returned";
            is $big->unpdl, [ 0, 0, 1, 2, 3, 0, 0, 0 ], "$type: a slice passed for the result changes its parent";

            my $mixed = zeroes($pdl == long ? double : long, 8);    # an ndarray of another type receives converted values
            $r->run(sequence($pdl, 3), $mixed->slice('2:4'));
            is $mixed->unpdl, [ 0, 0, 1, 2, 3, 0, 0, 0 ], "$type: so does a slice of another type";
        }

        my $r2 = PerCUDA->new(
            engine   => $engine,
            source   => 'my ($i, $j) = thread_index(); $c->[$i][$j] = $a->[$i][$j] + 1;',
            argument => [ a => 'int', c => 'int' ]
        );
        my $big = zeroes(long, 2, 3);
        my $out = $big->xchg(0, 1);
        $r2->run(sequence(long, 3, 2), $out);
        is $out->unpdl, [ [ 1, 2, 3 ], [ 4, 5, 6 ] ], 'a transposed view holds the result';
        is $big->unpdl, [ [ 1, 4 ], [ 2, 5 ], [ 3, 6 ] ], 'and its parent too';

        my $pc    = PerCUDA->context(engine => $engine);
        my $array = $pc->array([ 1, 2, 3 ], type => 'float');
        my $base  = zeroes(float, 8);
        $array->get(into => $base->slice('2:4'));
        is $base->unpdl, [ 0, 0, 1, 2, 3, 0, 0, 0 ], 'get(into => view) changes the parent';

        my $grid  = $pc->array([ [ 1, 2, 3 ], [ 4, 5, 6 ] ], type => 'int');
        my $plane = zeroes(long, 3, 2);
        $grid->get(into => $plane);
        is $plane->unpdl, [ [ 1, 2, 3 ], [ 4, 5, 6 ] ], 'get(into => ndarray) of 2 dimensions';

        # a view of other dims would be reshaped and detached from its parent
        my $parent = zeroes(float, 8);
        like dies { $array->get(into => $parent->slice('0:1')) },
            qr/PerCUDA: into must have the dims of the array \[3\] or be empty, not \[2\] at $here/,
            'get(into => a view of other dims) dies';
        is $parent->unpdl, [ (0) x 8 ], 'and leaves the parent alone';
    };

    subtest "$engine: get(into => ndarray) wants the matching type" => sub {
        my $pc = PerCUDA->context(engine => $engine);
        for my $case ([ int => double ], [ int => float ], [ float => double ], [ double => long ], [ float => long ]) {
            my ($type, $other) = @$case;
            my $array = $pc->array([ 1, 2 ], type => $type);
            my $into  = zeroes(PDL::Type->new($other), 2);
            my $err   = dies { $array->get(into => $into) };
            like $err,
                qr/PerCUDA: into must have the matching type \(an $type array needs a \w+ ndarray, not a $other one\) at $here/,
                "$type array, $other ndarray";
            is $into->unpdl, [ 0, 0 ], 'the ndarray is left alone';
        }
        my $into = zeroes(float, 2);
        is $pc->array([ 1.5, 2 ], type => 'float')->get(into => $into)->unpdl, [ 1.5, 2 ], 'the matching type';
    };

    subtest "$engine: floating point ndarray for an int argument" => sub {
        my $r = PerCUDA->new(
            engine   => $engine,
            source   => 'my ($i) = thread_index(); $c->[$i] = $a->[$i];',
            argument => [ a => 'int', c => 'int' ]
        );
        my $pc     = PerCUDA->context(engine => $engine);
        my @values = (1.7, -2.7, 2147483647.5, -2147483648.5, 0.9, -0.9, 1e9);

        # as for nested arrays: the fraction is cut toward zero (PDL's C cast does the same)
        my $want = $r->run([@values], [ (0) x @values ]);
        is $want, [ 1, -2, 2147483647, -2147483648, 0, 0, 1000000000 ], 'nested arrays';

        for my $pdl (double, float) {
            my @v        = $pdl == float ? (1.5, -2.5, 3e8, 0.25, -0.75) : @values;
            my $expected = $r->run([@v],            [ (0) x @v ]);
            my $got      = $r->run(pdl($pdl, [@v]), zeroes(long, scalar @v));
            is $got->unpdl,                                     $expected, "a $pdl ndarray gives the same";
            is $pc->array(pdl($pdl, [@v]), type => 'int')->get, $expected, 'array() too';
            my $array = $pc->array(dims => [ scalar @v ], type => 'int');
            is $array->set(pdl($pdl, [@v]))->get, $expected, 'set() too';
        }
        my $two = pdl(double, [ [ 2e9, 1.5 ], [ -1.5, 0.5 ] ]);
        my $r2  = PerCUDA->new(
            engine   => $engine,
            source   => 'my ($i, $j) = thread_index(); $c->[$i][$j] = $a->[$i][$j];',
            argument => [ a => 'int', c => 'int' ]
        );
        is $r2->run($two, zeroes(long, 2, 2))->unpdl, [ [ 2000000000, 1 ], [ -1, 0 ] ], 'two dimensions';
        is $r->run(pdl(double, [ 1.5, 2.5, 3.5, 4.5, 5.5, 6.5 ])->slice('1:4:2'), zeroes(long, 2))->unpdl, [ 2, 4 ],
            'a view';
    };

    subtest "$engine: bad values" => sub {
        my $r   = PerCUDA->new(engine => $engine, source => $plus, argument => [ a => 'float', c => 'float' ]);
        my $pc  = PerCUDA->context(engine => $engine);
        my $bad = pdl(float, [ 1, 2, 3 ]);
        $bad->setbadat(1);
        like dies { $r->run($bad, zeroes(float, 3)) },
            qr/PerCUDA: ndarray 'a' holds PDL bad values, which are not supported \(replace them first\) at $here/,
            'run';
        like dies { $pc->array($bad, type => 'float') }, qr/PerCUDA: the ndarray holds PDL bad values.* at $here/,
            'array()';
        like dies { $pc->array(dims => [3], type => 'float')->set($bad) },
            qr/PerCUDA: the ndarray holds PDL bad values.* at $here/,
            'set()';
        my $flagged = pdl(float, [ 1, 2, 3 ]);
        $flagged->badflag(1);
        is $r->run($flagged, zeroes(float, 3))->unpdl, [ 2, 3, 4 ], 'the flag alone is no harm, only bad values are';
    };
}

done_testing;
