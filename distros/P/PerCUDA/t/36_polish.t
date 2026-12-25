use v5.40;
use Test2::V0;
use PerCUDA;
use PerCUDA::Reduce;

my sub f0 (@v) {
    return [ map { sprintf '%.0f', $_ } @v ];
}

my sub perl_run ($source, $arguments, %args) {
    return PerCUDA->new(engine => 'perl', argument => $arguments, source => $source, %args);
}

subtest 'a written scalar argument is private to each thread' => sub {
    for my $jobs (1, 3) {
        my $r = perl_run(
            'my $i = thread_index(); $n = $n + 1; $o->[$i] = $n;',
            [ o => 'int', n => 'int' ],
            returns        => ['o'],
            perl_processes => $jobs,
        );
        is scalar $r->run([ (0) x 6 ], 0), [ (1) x 6 ], "n assigned in the kernel, perl_processes $jobs";
    }
    my $r = perl_run(
        'my ($i, $j) = thread_index(); $n += 2 if $j == 0; $o->[$i][$j] = $n;',
        [ o => 'int', n => 'int' ],
        returns => ['o'],
    );
    is scalar $r->run([ map { [ (0) x 3 ] } 1 .. 2 ], 5), [ [ 7, 5, 5 ], [ 7, 5, 5 ] ], 'compound assignment';
};

subtest 'writes_own_rows is false when a written array is read elsewhere' => sub {
    my %kernel = (
        'previous element' => [ 'my $i = thread_index(); $a->[$i] = $a->[$i-1] + 1 if $i > 0;', [ a => 'int' ] ],
        'previous row'     =>
            [ 'my ($i, $j) = thread_index(); $o->[$i][$j] = $o->[$i-1][$j] + 1 if $i > 0;', [ o => 'int' ] ],
        'scratch array' =>
            [ 'my $i = thread_index(); $s->[$i] = $i; $o->[$i] = $s->[$i-1] if $i > 0;', [ s => 'int', o => 'int' ] ],
    );
    for my $name (sort keys %kernel) {
        my ($source, $arguments) = @{ $kernel{$name} };
        my $dim2  = $source =~ /\$j/;
        my @names = @$arguments[ grep { !($_ % 2) } 0 .. $#$arguments ];
        my $fresh = sub {
            map {
                $dim2
                    ? [ map { [ (0) x 4 ] } 1 .. 8 ]
                    : [ (0) x 8 ]
            } @names;
        };
        my @results;
        for my $jobs (1, 4) {
            my $r = perl_run($source, $arguments, returns => \@names, perl_processes => $jobs);
            push @results, [ $r->run($fresh->()) ];
        }
        is $results[1], $results[0], "$name: 4 processes equal 1 process";
    }
    my $own = perl_run('my $i = thread_index(); $a->[$i] = $a->[$i] + 1;', [ a => 'int' ], returns => ['a']);
    is scalar $own->run([ (1) x 4 ]), [ (2) x 4 ], 'own element still works';
};

subtest 'empty statements' => sub {
    my $r = perl_run('my $i=thread_index(); ;$o->[$i]=1;', [ o => 'int' ], returns => ['o']);
    is scalar $r->run([ (0) x 3 ]), [ 1, 1, 1 ], 'bare ;';
    $r = perl_run(';;my $i=thread_index(); if ($i > 0) { ; } $o->[$i]=2; { }', [ o => 'int' ], returns => ['o']);
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    is scalar $r->run([ (0) x 3 ]), [ 2, 2, 2 ], 'leading ; and empty blocks';
    is \@warnings,                  [],          'no warnings';
};

subtest 'double precision is IEEE on integral values' => sub {
    my $r = perl_run(
        'my $x = thread_index(); my $a = $in->[$x]; my $b = $a - 1.0; $out->[$x] = $a * $a - $b * $b;',
        [ in => 'double', out => 'double' ],
        precision => 'double',
        returns   => ['out'],
    );
    is f0(@{ scalar $r->run([123456789.0], [0]) }), [246913576], 'a*a - b*b';

    $r = perl_run(
        'my $x = thread_index(); my $v = $in->[$x]; $v += 1.0; $v += 1.0; $out->[$x] = $v; $out->[$x + 1] = $v++;',
        [ in => 'double', out => 'double' ],
        precision => 'double',
        returns   => ['out'],
    );
    is f0(@{ scalar $r->run([9007199254740991.0], [ 0, 0 ]) }), [ 9007199254740992, 9007199254740992 ],
        '+= and ++ round';

    my ($sum) = PerCUDA::Reduce::replay([ 9007199254740991.0, 1.0, 1.0 ], 'sum', 'd', 1);
    is f0($sum), [9007199254740992], 'reduction replay';

    $r = perl_run(
        'my $x = thread_index(); $out->[$x] = $in->[$x] ** 7;',
        [ in => 'double', out => 'double' ],
        precision => 'double',
        returns   => ['out'],
    );
    is f0(@{ scalar $r->run([255.0], [0]) }), [70110209207109376], 'powi';

    # compared as strings: %.0f would round a 64-bit integer to a double too
    $r = perl_run(
        'my $x = thread_index(); $out->[$x] = $in->[$x] ** $e->[$x];',
        [ in => 'double', e => 'double', out => 'double' ],
        precision => 'double',
        returns   => ['out'],
    );
    my $want = unpack 'd', pack 'd', 7**21;
    is [ map { "$_" } @{ scalar $r->run([ 7.0, -7.0 ], [ 21.0, 21.0 ], [ 0, 0 ]) } ], [ "$want", '-' . $want ],
        '** with a double exponent';
};

subtest 'perl_processes keeps integers beyond 2**53 in mode fast' => sub {
    for my $type (qw(double float)) {
        my @got = map {
            my $r = perl_run(
                'my ($i, $j) = thread_index(); $o->[$i][$j] = $a->[$i][$j] * $a->[$i][$j] * 3;',
                [ a => $type, o => $type ],
                mode           => 'fast',
                returns        => ['o'],
                perl_processes => $_,
            );
            join ' ', map { "@$_" } @{ scalar $r->run([ [ 123456789, 2 ], [ 5, 7 ] ], [ [ 0, 0 ], [ 0, 0 ] ]) };
        } 1, 2;
        is $got[1], $got[0], "$type: 2 processes give what 1 does";
        like $got[0], qr/\A45724736250571563 /, "$type: the integer product is kept";
    }
};

subtest 'no imprecision warning' => sub {
    my $r = perl_run(
        'my $x = thread_index(); my $v = $in->[$x]; $v++; $out->[$x] = $v;',
        [ in => 'double', out => 'double' ],
        precision => 'double',
        returns   => ['out'],
    );
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    $r->run([1e30], [0]);
    is \@warnings, [], 'no warning';
};

subtest 'long expressions do not warn about deep recursion' => sub {
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $sum    = join ' + ', map { "\$in->[\$i] * $_.0" } 1 .. 200;
    my $nested = '$in->[$i]';
    $nested = "($nested + 1.0)" for 1 .. 50;
    for my $e ($sum, $nested) {
        my $r = perl_run("my \$i = thread_index(); \$out->[\$i] = $e;", [ in => 'float', out => 'float' ]);
        $r->cuda_source;
        $r->run([1], [0]);
    }
    is \@warnings, [], 'no warning';
};

done_testing;
