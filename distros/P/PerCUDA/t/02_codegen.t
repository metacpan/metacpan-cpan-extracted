use v5.40;
use Test2::V0;
use PerCUDA;
use PerCUDA::Compiler;
use Data::Dumper qw(Dumper);

subtest 'perl engine: results of hoisted rows and chained int sums' => sub {

    # A thread that never touches a written array does not grow it.
    my $guarded = PerCUDA->new(
        engine   => 'perl',
        argument => [ out => 'i', n => 'i' ],
        returns  => ['out'],
        size     => [ 6, 2 ],
        source   => 'my ($x, $y) = thread_index(); $out->[$x][$y] = $x + $y if $x < $n;',
    );
    is scalar $guarded->run([ [ 9, 9 ], [ 9, 9 ], [ 9, 9 ] ], 3), [ [ 0, 1 ], [ 1, 2 ], [ 2, 3 ] ],
        'rows beyond a bounds check are not created';
    my $wrap = PerCUDA->new(
        engine   => 'perl',
        argument => [ in => 'i', out => 'i' ],
        returns  => ['out'],
        source   => 'my $x = thread_index(); my $v = $in->[$x];'
            . ' $out->[$x] = $v + $v + $v - $x + 2147483647 - -2147483648 + ($v - 5) % 3;',
    );
    my sub i32 ($v) { return (($v + 2**31) % 2**32) - 2**31 }
    my @in = (0, 1, -1, 2**31 - 1, -2**31, 1234567890, -987654321);
    is $wrap->run([@in], []), [
        map {
            my $v = $in[$_];
            i32(i32(3 * $v - $_ + 2**32 - 1) + i32($v - 5) % 3)
        } 0 .. $#in
        ],
        'a chain of int sums wraps like 32-bit integers';
};

subtest 'write analysis' => sub {
    my sub analyze ($source) {
        my $ast = PerCUDA::Parser->new(source => 'my ($x, $y) = thread_index(); ' . $source)->parse;

        # the analyzer takes the dimension count that the kernel declares
        return PerCUDA::Analyzer->new(
            ast => $ast,
            'dim', PerCUDA::Analyzer::index_dim($ast), arguments => [ [ a => 'f' ], [ out => 'f' ] ]
        );
    }
    my sub covered ($source) { return analyze($source)->args->[1]{covered} }

    ok covered('my $v = $a->[$x][$y]; $out->[$x][$y] = $v;'), 'unconditional store into the own element';
    ok !covered('$out->[$y][$x] = 1;'),                       'transposed store';
    ok !covered('return if $x; $out->[$x][$y] = 1;'),         'store after a return';
    ok !covered('$out->[$x][$y] = 1 if $y;'),                 'conditional store';
    ok !covered('$out->[$x][$y] = $out->[$x][$y] + 1;'),      'array is read';
    ok !covered('$x = 0; $out->[$x][$y] = 1;'),               'thread index reassigned';

    ok analyze('$out->[$x][0] = 1; $out->[$x][$y] += 2;')->writes_own_rows, 'all stores use $x first';
    ok !analyze('$out->[$y][$x] = 1;')->writes_own_rows,                    'store into another row';
    ok !analyze('$out->[$x][$y] = $out->[$x-1][$y] + 1;')->writes_own_rows, 'read of a row another thread writes';
    ok !analyze('$out->[$x][$y] = $a->[$x][$y]; $a->[$x][$y] = $out->[$y][$x];')->writes_own_rows,
        'read of another row of a written array';
    ok analyze('$out->[$x][$y] = $a->[$x-1][$y] + $out->[$x][$y-1];')->writes_own_rows,
        'reads of other rows of arrays never written';
};

my sub same_result ($x, $y) {
    local $Data::Dumper::Sortkeys = 1;
    local $Data::Dumper::Indent   = 0;
    return Dumper($x) eq Dumper($y);
}
subtest 'generated code: no fused multiply-add, no checks unless asked' => sub {

    # NVRTC must not fuse a * b + c, or the GPU would differ from the perl engine
    my $compiler = PerCUDA::Compiler->new(context => bless({}, 'FakeContext'), cache_dir => undef);
    ok scalar(grep { $_ eq '--fmad=false' } @{ $compiler->{options} }), 'NVRTC is called with --fmad=false';

    my $plain = PerCUDA->new(
        engine   => 'perl',
        argument => [ in => 'f', out => 'f' ],
        returns  => ['out'],
        source   => 'my $x = thread_index(); $out->[$x] = $in->[$x];'
    );
    unlike $plain->cuda_source, qr/percuda_at|percuda_err/, 'without check, the CUDA code has no checks';
    unlike $plain->perl_source, qr/Runtime::at/,            'nor the perl code';
};

sub FakeContext::compute_capability { return (8, 0) }

# ---- the analyzer's proofs, searched with generated kernels ------------------
#
# The analyzer claims two things that let the perl engine skip work:
#   covered:         an output that is never read and stored unconditionally
#                    by every thread into its own element needs no upload;
#   writes_own_rows: stores and reads of written arrays stay in the thread's
#                    own row, so rows can go to different processes.
# Both are checked on the perl engine against runs that do not trust them:
# with prefilled outputs, the result must not change when `covered` is
# switched off (the test localizes the private field instead of asking lib/
# for an option), nor when the kernel runs in several processes. A wrong
# proof shows as a different result.

# [ name, rank of the grid, source ]; the first rows are the hand-picked cases
# of t/36_polish.t and t/38_review_engine.t (copied, not moved, while PR #15 is open)
my @TABLE = (
    [ 'previous element',      1, 'my $i = thread_index(); $o->[$i] = $o->[$i-1] + 1 if $i > 0;' ],
    [ 'previous row',          2, 'my ($i, $j) = thread_index(); $o->[$i][$j] = $o->[$i-1][$j] + 1 if $i > 0;' ],
    [ 'scratch array',         1, 'my $i = thread_index(); $p->[$i] = $i; $o->[$i] = $p->[$i-1] if $i > 0;' ],
    [ 'own element',           1, 'my $i = thread_index(); $o->[$i] = $o->[$i] + 1;' ],
    [ 'plain store',           2, 'my ($i, $j) = thread_index(); $o->[$i][$j] = $a->[$i][$j] + 1;' ],
    [ 'both orders',           2, 'my ($i, $j) = thread_index(); $o->[$i][$j] = 1; $o->[$j][$i] = 2;' ],
    [ 'lookup table',          1, 'my $i = thread_index(); $o->[$i] = $a->[$i % 2];' ],
    [ 'guarded store',         1, 'my $i = thread_index(); if ($i < 2) { $o->[$i] = $a->[$i] }' ],
    [ 'store after return',    1, 'my $i = thread_index(); return if $i > 3; $o->[$i] = 1;' ],
    [ 'store on one column',   2, 'my ($i, $j) = thread_index(); $o->[$i][$j] = 1 if $j == 0;' ],
    [ 'else branch only',      1, 'my $i = thread_index(); if ($i < 3) { $p->[$i] = 1; } else { $o->[$i] = 2; }' ],
    [ 'loop that may not run', 1, 'my $i = thread_index(); for my $k (0 .. $n - 1) { $o->[$i] = $k; }' ],
    [ 'shadowed index',        1, 'my $i = thread_index(); { my $i = 0; $o->[$i] = 1; }' ],
    [ 'aliased index',         2, 'my ($i, $j) = thread_index(); my $u = $j; $o->[$i][$u] = 1;' ],
    [ 'conditional expression store', 1, 'my $i = thread_index(); $i < 3 && ($o->[$i] = 1);' ],
    [ 'index reassigned',             1, 'my $i = thread_index(); $i = 0; $o->[$i] = 1;' ],
);

# A small generator of kernels. Indexes stay inside the grid (square grids,
# outputs at least as big), so every kernel is defined on the perl engine.
my sub generate ($rng, $dim) {
    my @T = $dim == 1 ? ('i') : ('i', 'j');
    my (@aliases, $serial);
    my $pick   = sub (@list) { $list[ int($rng->() * @list) ] };
    my $chance = sub ($p) { $rng->() < $p };

    my ($index, $expr, $cond, $store, $block);
    $index = sub () {
        return join '', map {
            my $k = $_;
            my @choices =
                (("\$$T[$k]") x 7, '0', "(\$$T[$k] + 1) % 3", map { $_->[0] } grep { $_->[1] == $k } @aliases);
            push @choices, "\$$T[ 1 - $k ]" if $dim == 2;
            '[' . $pick->(@choices) . ']';
        } 0 .. $dim - 1;
    };
    $expr = sub ($depth, @vars) {
        my $c = $rng->();
        return $pick->(0 .. 9)      if $c < 0.2 || $depth <= 0;
        return '$a->' . $index->()  if $c < 0.4;
        return '$n'                 if $c < 0.45;
        return '$' . $pick->(@vars) if $c < 0.6 && @vars;
        return '$' . $pick->(@T)    if $c < 0.7;
        return '$o->' . $index->()  if $c < 0.75;
        return
              '('
            . $cond->($depth - 1, @vars) . ' ? '
            . $expr->($depth - 1, @vars) . ' : '
            . $expr->($depth - 1, @vars) . ')'
            if $c < 0.85;
        return '(' . $expr->($depth - 1, @vars) . ' ' . $pick->('+', '-', '*') . ' ' . $expr->($depth - 1, @vars) . ')';
    };
    $cond = sub ($depth, @vars) {
        my $simple = sub {
            my $kind = $rng->();
            return '$' . $pick->(@T) . ' ' . $pick->('<', '==', '>') . ' ' . $pick->(0, 1, 2) if $kind < 0.4;
            return '$n > 0'                                                                   if $kind < 0.5;
            return '$' . $pick->(@T) . ' % 2'                                                 if $kind < 0.6;
            return $expr->(1, @vars) . ' > ' . $pick->(2, 4, 6);
        };
        my $c = $rng->();
        return $simple->()                                                             if $c < 0.6 || $depth <= 0;
        return '(' . $simple->() . ' ' . $pick->('&&', '||') . ' ' . $simple->() . ')' if $c < 0.85;
        return '!(' . $simple->() . ')';
    };
    $store = sub (@vars) {
        return '$' . $pick->(qw(o o o p)) . '->' . $index->() . ' ' . $pick->(qw(= = = +=)) . ' ' . $expr->(2, @vars);
    };
    $block = sub ($depth, $in_loop, @vars) {
        my @out;
        for (1 .. 1 + int($rng->() * 3)) {
            my $c = $rng->();
            if    ($c < 0.30) { push @out, $store->(@vars) . ';' }
            elsif ($c < 0.40) { push @out, $store->(@vars) . ' if ' . $cond->(1, @vars) . ';' }
            elsif ($c < 0.45) { push @out, $cond->(1, @vars) . ' && (' . $store->(@vars) . ');' }
            elsif ($c < 0.60 && $depth > 0) {
                my $text =
                    'if (' . $cond->(1, @vars) . ') { ' . join(' ', $block->($depth - 1, $in_loop, @vars)) . ' }';
                $text .= ' else { ' . join(' ', $block->($depth - 1, $in_loop, @vars)) . ' }' if $chance->(0.5);
                push @out, $text;
            }
            elsif ($c < 0.72 && $depth > 0) {
                my $k     = 'k' . $serial++;
                my $bound = $pick->('$n', '$n', '2', '$' . $pick->(@T));
                my $head =
                    $chance->(0.7) ? "for my \$$k (0 .. $bound - 1)" : "for (my \$$k = 0; \$$k < $bound; \$$k++)";
                push @out, "$head { " . join(' ', $block->($depth - 1, 1, @vars, $k)) . ' }';
            }
            elsif ($c < 0.78 && $in_loop) { push @out, $pick->('next', 'last') . ' if ' . $cond->(1, @vars) . ';' }
            elsif ($c < 0.82)             { push @out, 'return if ' . $cond->(1, @vars) . ';' }
            elsif ($c < 0.88) {
                my $v = 'v' . $serial++;
                push @out,  "my \$$v = " . $expr->(2, @vars) . ';';
                push @vars, $v;
            }
            elsif ($c < 0.91 && $depth > 0) {    # a thread variable shadowed in an inner block
                push @out, '{ my $' . $pick->(@T) . ' = ' . $pick->(0, 1) . '; ' . $store->(@vars) . '; }';
            }
            elsif ($c < 0.94) { push @out, '$' . $pick->(@T) . ' = ' . $pick->(0, '$' . $pick->(@T)) . ';' }
            else              { push @out, $store->(@vars) . ';' }
        }
        return @out;
    };

    my @head;    # aliases of the thread index, visible to the whole kernel
    for (1 .. int($rng->() * 3)) {
        my $name = 'u' . $serial++;
        my $axis = int($rng->() * $dim);
        push @head,    "my \$$name = \$$T[$axis];";
        push @aliases, [ "\$$name", $axis ];
    }
    my @first = $chance->(0.6) ? ($store->() . ';') : ();    # often an unconditional store first
    my $decl = $dim == 1 ? 'my $i = thread_index();' : 'my ($i, $j) = thread_index();';
    return join ' ', $decl, @head, @first, $block->(3, 0);
}

my sub nested ($dim, $size, $next) {
    my $build;
    $build = sub ($d) {
        $d == $dim ? $next->() : [ map { $build->($d + 1) } 1 .. $size ];
    };
    return $build->(0);
}

# fresh arguments: an input of the grid's shape, two prefilled outputs
my sub fresh ($dim, $grid, $extra) {
    my $x = 0;
    return (
        nested($dim, $grid,          sub { ($x++ * 7) % 10 }),
        nested($dim, $grid + $extra, sub { 100 + $x++ }),
        nested($dim, $grid + $extra, sub { 200 + $x++ }),
    );
}

my sub kernel ($source, $dim, $grid, %opt) {
    return PerCUDA->new(
        engine   => 'perl',
        size     => [ ($grid) x $dim ],
        argument => [ a => 'i', o => 'i', p => 'i', n => 'i' ],
        returns  => [ grep { $source =~ /\$$_->/ } qw(o p) ],
        source   => $source,
        %opt,
    );
}

subtest 'covered and writes_own_rows are sound on hand-picked and generated kernels' => sub {
    my $seed  = $ENV{PERCUDA_TEST_SEED} // 20261223;
    my $state = $seed % 2**31;
    my $rng   = sub { $state = ($state * 1103515245 + 12345) % 2**31; $state / 2**31 };    # the same on every perl

    my @cases = map { { name => $_->[0], dim => $_->[1], source => $_->[2] } } @TABLE;
    for my $k (1 .. $ENV{PERCUDA_TEST_KERNELS} // 400) {
        my $dim = $k % 3 ? 2 : 1;
        push @cases, { name => "generated #$k", dim => $dim, source => generate($rng, $dim) };
    }

    my ($covered, $rows, @failed) = (0, 0);
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    for my $case (@cases) {
        my $warned = sub ($name, $source) {
            my @other = splice @warnings;
            push @failed, "$name warns: @other\n  $source" if @other;
        };
        my ($name, $dim, $source) = @$case{qw(name dim source)};
        my $grid = $dim == 1 ? 7 : 4;
        my $r    = eval { kernel($source, $dim, $grid) };
        if (!$r) {
            push @failed, "$name does not build: $@\n  $source";
            next;
        }
        my $args = $r->{analyzer}->args;
        for my $extra (0, 1) {    # an output that is exactly the grid, and a bigger one
            for my $n (0, 2) {
                my @trusted = eval { [ $r->run(fresh($dim, $grid, $extra), $n) ] };
                push @failed, "$name does not run: $@\n  $source" and next if $@;
                my @saved = map { $_->{covered} } @$args;
                $_->{covered} = 0 for @$args;
                my @distrusted = eval { [ $r->run(fresh($dim, $grid, $extra), $n) ] };
                my $error      = $@;
                $args->[$_]{covered} = $saved[$_] for 0 .. $#saved;
                die $error if $error;
                push @failed, "$name (extra=$extra, n=$n): result changes without `covered`\n  $source"
                    unless same_result(\@trusted, \@distrusted);
            }
        }
        $covered++ if grep { $_->{covered} } @$args;
        $warned->($name, $source);
        next unless $r->{analyzer}->writes_own_rows;
        $rows++;
        my $split = kernel($source, $dim, $grid, perl_processes => 3);
        for my $n (0, 2) {
            my $one  = [ $r->run(fresh($dim, $grid, 1), $n) ];
            my $many = [ $split->run(fresh($dim, $grid, 1), $n) ];
            push @failed, "$name (n=$n): 3 processes differ from 1\n  $source" unless same_result($one, $many);
        }
    }
    is \@failed, [], "no unsound proof (seed $seed; PERCUDA_TEST_SEED reproduces)";
    cmp_ok $covered, '>=', 20, "the search reaches covered outputs ($covered kernels)";
    cmp_ok $rows,    '>=', 40, "and kernels that split into processes ($rows kernels)";
};

subtest 'a condition that is only a modulus raises no perl warning' => sub {
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $r = kernel('my $i = thread_index(); $i % 2 && ($o->[$i] = 1);', 1, 4);
    is scalar $r->run([ (0) x 4 ], [ (0) x 4 ], [ (0) x 4 ], 0), [ 0, 1, 0, 1 ], 'the result';

    # the value of && and || is the deciding operand, as a statement and as an expression
    for my $mode (qw(fast compat exact)) {
        my $v = sub ($source) {
            my $k = kernel("my \$i = thread_index(); $source", 1, 6, mode => $mode);
            return scalar $k->run([ 5, 0, 3, 0, 7, 9 ], [ (-1) x 6 ], [ (0) x 6 ], 0);
        };
        is $v->('$o->[$i] = $i % 3 && $a->[$i];'), [  0,  0,  3,  0,  7,  9 ], "$mode: % && a";
        is $v->('$o->[$i] = $i % 3 || $a->[$i];'), [  5,  1,  2,  0,  1,  2 ], "$mode: % || a";
        is $v->('$o->[$i] = $a->[$i] || $i % 4;'), [  5,  1,  3,  3,  7,  9 ], "$mode: a || %";
        is $v->('$o->[$i] = $a->[$i] && $i % 4;'), [  0,  0,  2,  0,  0,  1 ], "$mode: a && %";
        is $v->('$i % 2 || ($o->[$i] = 4);'),      [  4, -1,  4, -1,  4, -1 ], "$mode: % || statement";
        is $v->('$i % 2 && ($o->[$i] = 4);'),      [ -1,  4, -1,  4, -1,  4 ], "$mode: % && statement";
    }

    # a left operand converted to the type of the result (int to float)
    for my $mode (qw(fast compat exact)) {
        my $f = sub ($source) {
            PerCUDA->new(
                engine   => 'perl',
                mode     => $mode,
                argument => [ o => 'f' ],
                returns  => ['o'],
                size     => [4],
                source   => "my \$i = thread_index(); $source"
            )->run([]);
        };
        is scalar $f->('($i % 3) || ($o->[$i] = 2.5);'), [ 2.5, 0, 0, 2.5 ], "$mode: converted % || statement";
        is scalar $f->('my $g = 1.5; ($i % 3) && ($g = 2.5); $o->[$i] = $g;'), [ 1.5, 2.5, 2.5, 1.5 ],
            "$mode: converted % && statement";
        is scalar $f->('$o->[$i] = ($i % 3) || 2.5;'), [ 2.5, 1, 2, 2.5 ], "$mode: converted % || expression";
    }
    is \@warnings, [], 'no warnings';

    # only && and || are silenced: a useless statement of the kernel still warns
    my $useless = PerCUDA->new(
        engine   => 'perl',
        argument => [ o => 'f' ],
        returns  => ['o'],
        size     => [2],
        source   => 'my $i = thread_index(); $i + 1; $o->[$i] = 1.0;'
    );
    $useless->run([]);
    like \@warnings, [qr/Useless use .* in void context/], 'a useless statement still warns';
    @warnings = ();
    PerCUDA->new(
        engine   => 'perl',
        argument => [ o => 'f' ],
        returns  => ['o'],
        size     => [2],
        source   => 'my $i = thread_index(); my $g = 1.5; $g || ($i % 3); $o->[$i] = 1.0;'
    )->run([]);
    like \@warnings, [qr/Useless use of modulus/], 'so does a useless operand of ||, as in perl';
};

done_testing;
