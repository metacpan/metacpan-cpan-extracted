use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest;
use PerCUDA;
use PerCUDA::Data ();

sub with_pod : GPU ($a, $o) {
    my $i = thread_index();

=pod

Documentation inside a kernel: $a->[ { is not code.

=cut

    $o->[$i] = $a->[$i] + 1;    # after the POD
}

sub continued : GPU ($a, $o) {
    my $i = thread_index();
    my $x = abs($a->[$i]) * 2;    # a continued line, not POD
    $o->[$i] = $x;
}

my sub runner ($engine, %args) {
    return PerCUDA->new(
        engine   => $engine,
        argument => [ a => 'float', o => 'float' ],
        returns  => ['o'],
        source   => 'my ($i, $j) = thread_index(); $o->[$i][$j] = $a->[$i][$j] + 1;',
        %args,
    );
}

subtest 'an array stored at the thread index must cover the grid' => sub {
    for my $engine (both_engines) {
        my $r = runner($engine);
        for my $o ([ [ 0, 0 ], [ 0, 0 ], [ 0, 0 ] ], [ [ 0, 0, 0 ] ]) {
            my $err = dies { $r->run([ [ 1, 2, 3 ], [ 4, 5, 6 ] ], $o) };
            like $err, qr/\APerCUDA: array 'o' has \d+ elements along dimension \d .* grid \(2 x 3\)/,
                "$engine: too small";
            like $err, qr/ at \S*38_review_engine\.t line \d+/, "$engine: points at the caller";
        }
        is $r->run([ [ 1, 2 ], [ 3, 4 ] ], []), [ [ 2, 3 ], [ 4, 5 ] ], "$engine: an empty output is sized to the grid";
        my $big = $r->run([ [ 1, 2 ], [ 3, 4 ] ], [ [ 0, 0, 7 ], [ 0, 0, 7 ], [ 0, 0, 7 ] ]);
        is $big, [ [ 2, 3, 7 ], [ 4, 5, 7 ], [ 0, 0, 7 ] ], "$engine: a larger output keeps its own shape";

        my $pc  = PerCUDA->context(engine => $engine);
        my $dev = $pc->array(type => 'float', dims => [ 2, 2 ]);
        like dies { $r->run([ [ 1, 2, 3 ], [ 4, 5, 6 ] ], $dev) }, qr/array 'o' has 2 elements along dimension 1 /,
            "$engine: a device array smaller than the grid";
    }
};

subtest 'every thread axis of a position is checked' => sub {
    for my $engine (both_engines) {
        my $r = PerCUDA->new(
            engine   => $engine,
            argument => [ o => 'float' ],
            size     => [ 3, 2 ],
            returns  => ['o'],
            source   => 'my ($i, $j) = thread_index(); $o->[$i][$j] = 1; $o->[$j][$i] = 2;',
        );
        like dies { $r->run([ [ 0, 0, 0 ], [ 0, 0, 0 ] ]) }, qr/array 'o' has 2 elements along dimension 0 /,
            "$engine: \$o->[\$i][\$j] and \$o->[\$j][\$i]";
        ok lives {
            $r->run([ map { [ 0, 0, 0 ] } 1 .. 3 ])
        }, "$engine: 3 x 3 covers both";
    }
};

subtest 'arrays that are not indexed by the thread are not checked' => sub {
    for my $engine (both_engines) {
        my $r = PerCUDA->new(
            engine   => $engine,
            size     => 'o',
            argument => [ t => 'float', o => 'float' ],
            returns  => ['o'],
            source   => 'my $i = thread_index(); $o->[$i] = $t->[$i % 2];',
        );
        is $r->run([ 5, 6 ], [ 0, 0, 0, 0 ]), [ 5, 6, 5, 6 ], "$engine: a lookup table";
        my $g = PerCUDA->new(
            engine   => $engine,
            size     => 'a',
            argument => [ a => 'float', o => 'float' ],
            returns  => ['o'],
            source   => 'my $i = thread_index(); if ($i < 2) { $o->[$i] = $a->[$i] }',
        );
        is $g->run([ 1, 2, 3, 4 ], [ 0, 0 ]), [ 1, 2 ], "$engine: a guarded store";
    }
};

subtest 'integers beyond 2**53 convert to float in one rounding' => sub {
    my $v   = (1 << 60) + (1 << 36) + 1;    # a double gives 2**60 first, the nearest float is 2**60 + 2**37
    my $up  = 2**60 + 2**37;
    my $tie = (1 << 60) + (1 << 36);    # exactly between two floats: even
    my $big = 18446744073709551615;    # a UV
    my $low = -9223372036854775807 - 1;
    my @in  = ($v, -$v, "$v", "-$v", $tie, $big, $low, 16777217, 16777219, 5, 2.5, 1e30, "7");
    my @want =
        ($up, -$up, $up, -$up, 2**60, 2**64, -2**63, 16777216, 16777220, 5, 2.5, unpack('f', pack('f', 1e30)), 7);
    for my $engine (both_engines) {
        my $pc = PerCUDA->context(engine => $engine);
        is $pc->array([ \@in ], type => 'float')->get, [ \@want ], "$engine: array elements";
        is $pc->array(type => 'float', dims => [1])->fill($v)->get, [$up], "$engine: fill";
        my $r = PerCUDA->new(
            engine   => $engine,
            size     => 'o',
            argument => [ k => 'float', o => 'float' ],
            returns  => ['o'],
            source   => 'my $i = thread_index(); $o->[$i] = $k;',
        );
        is $r->run($v,   [0]), [$up], "$engine: scalar argument";
        is $r->run("$v", [0]), [$up], "$engine: scalar argument given as a string";
    }
    my $nan = 9**9**9 / 9**9**9;
    is PerCUDA::Data::convert_array([ [ $nan, $v ] ], 2, 'f')->[0][1], $up,
        'a leading nan does not hide a large integer';
    is PerCUDA::Data::convert_array([ [ 1.5, 0.1 ] ], 2, 'f')->[0], [ 1.5, unpack('f', pack('f', 0.1)) ],
        'small values are as before';
};

subtest 'POD inside a :GPU sub is skipped' => sub {
    is with_pod([ 1, 2, 3 ], []),  [ 2, 3, 4 ], 'the kernel runs';
    is continued([ 1, 2, 3 ], []), [ 2, 4, 6 ], 'a line starting with = after an unfinished statement is code';
};

subtest 'ndarrays of types the driver does not know' => sub {
    skip_all('PDL is not installed') unless eval { require PDL::Lite; PDL::Lite->import; 1 };
    for my $engine (ndarray_engines) {
        for my $type (qw(float double int)) {
            my $r = PerCUDA->new(
                engine   => $engine,
                argument => [ a => $type, o => $type ],
                returns  => ['o'],
                source   => 'my $i = thread_index(); $o->[$i] = $a->[$i] * 2;',
            );
            my $in  = PDL->pdl(PDL::Type->new('ldouble'), [ 1, 2, 3 ]);
            my $out = PDL->pdl(PDL::Type->new('ldouble'), [ 0, 0, 0 ]);
            $r->run($in, $out);
            is $out->type . '', 'ldouble',   "$engine/$type: the output keeps its type";
            is $out->unpdl,     [ 2, 4, 6 ], "$engine/$type: results are written back";
        }
    }
    my $ld = PDL->pdl(PDL::Type->new('ldouble'), [ 1.5, 2 ]);
    is PerCUDA::Data::driver_ndarray($ld)->type . '', 'double',  'converted for the driver';
    is $ld->type . '',                                'ldouble', 'the caller\'s ndarray is not changed';
    my $f = PDL->pdl(PDL::Type->new('float'), [1]);
    ref_is PerCUDA::Data::driver_ndarray($f), $f, 'supported types are passed as they are';
};

subtest 'the no usable GPU error does not name where perl died' => sub {
    sub k : GPU ($a) { my $i = thread_index(); $a->[$i] = 1 }
    my $err = dies { PerCUDA->new(source => \&k, engine => 'gpu', device => 99) };
    like $err,   qr/\APerCUDA: no usable GPU \(device 99\): \S/, 'the error';
    unlike $err, qr/GPU\.pm line \d+/,                           'without the location inside PerCUDA';
    like $err,   qr/ at \S*38_review_engine\.t line \d+/,        'it points at the caller';
};

subtest 'the GPU engine rejects arrays its 32-bit indices cannot address' => sub {
    require PerCUDA::Engine::GPU;
    require PerCUDA::Reduce;
    ok lives { PerCUDA::Engine::GPU::_check_elements('array', [ 46340, 46340 ]) }, 'below 2**31 elements';
    ok lives { PerCUDA::Engine::GPU::_check_elements('array', [ 2**31 - 1 ]) },    'the largest size';
    like dies { PerCUDA::Engine::GPU::_check_elements("array 'a'", [ 65536, 32768 ]) },
        qr/\APerCUDA: array 'a' has 2147483648 elements, more than the 2147483647 the GPU engine can index/,
        'one more';
    like PerCUDA::Reduce::cuda_source('sum', 'f'), qr/long long k = /, 'reductions count with 64 bits';
};

done_testing;
