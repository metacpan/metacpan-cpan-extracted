use v5.36;
use Test2::V0;
use Test2::Tools::FastCheck;

subtest func => sub {
    fc->assert(
        fc->property(
            fc->func(fc->nat),
            fc->array(fc->anything),
            sub ($f, $args) {
                my $value = $f->(@$args);
                die 'not pure' if $f->(@$args) != $value;
                die 'the clone differs' if fc->clone_if_needed($f)->(@$args) != $value;
                return;
            }
        )
    );

    pass 'pure, even once cloned';

    my ($f) = fc->sample(fc->func(fc->constant('out')), seed => 1, num_runs => 1);
    is $f->(1, [2]), 'out', 'returns a value from the arbitrary';
    like fc->stringify($f),
         qr/\Asub \(\@args\) \{\n  # With hash and stringify coming from fc\n  # \[1,\[2\]\] => "out"\n/,
         'prints the calls';

    my $code =
            fc->stringify($f) =~ s/hash\(/fc->hash(/gr =~ s/stringify\(\\/fc->stringify(\\/gr;
    is eval("use v5.36; $code")->(5), 'out', 'the printed function can be evaluated'
       or diag "$@\n$code";
    is ref($f), 'Test2::Tools::FastCheck::Callable', 'class';
};

subtest compare_func => sub {
    fc->assert(
        fc->property(
            fc->compare_func,
            fc->nat,
            fc->nat,
            fc->nat,
            sub ($cmp, $x, $y, $z) {
                die 'not reflexive' if $cmp->($x, $x) != 0;
                die 'not antisymmetric' if ($cmp->($x, $y) <=> 0) != -($cmp->($y, $x) <=> 0);
                die 'not transitive'
                    if $cmp->($x, $y) <= 0 && $cmp->($y, $z) <= 0 && $cmp->($x, $z) > 0;
                return;
            }
        )
    );

    fc->assert(
        fc->property(
            fc->compare_boolean_func,
            fc->nat,
            fc->nat,
            sub ($lt, $x, $y) {
                die 'both lower than the other' if $lt->($x, $y) && $lt->($y, $x);
                die 'lower than itself' if $lt->($x, $x);
                return;
            }
        )
    );

    pass 'consistent orders';
};

subtest gen => sub {
    my $details = fc->check(
        fc->property(
            fc->gen,
            sub ($g) {
                my $size = $g->(nat => 100);
                my $text = $g->(\&My::Test::text_of, 'a', 3);
                $size < 10 || length($text) < 1;
            }
        ),
        seed     => 1,
        num_runs => 1000
    );

    is [ $details->{counterexample}[0]->values ], [ 10, 'a' ], 'shrunk';
    is fc->stringify($details->{counterexample}), '[[10,"a"]]',
       'printed as the list of the produced values';
    like dies {
        fc->assert(fc->property(fc->gen, sub ($g) { $g->(fc->nat, 3) }), seed => 1)
    }, qr/No arguments expected when passing an arbitrary/, 'misuse';

    my ($g) = fc->sample(fc->gen, seed => 3, num_runs => 1);
    my @values = map { $g->(nat => 1000) } 1 .. 5;
    my $clone  = fc->clone_if_needed($g);

    is [ map { $clone->(nat => 1000) } 1 .. 5 ], \@values,
       'a clone starts again from the beginning';
};

subtest 'the same arguments give the same arbitrary' => sub {
    my sub nested ($depth) { my $data = 1; $data = [$data] for 1 .. $depth; return $data }

    my sub is_same ($x, $y) {
        return Test2::Tools::FastCheck::Arbitrary::Generator::_is_equal($x, $y) ? 1 : 0;
    }

    is is_same(@$_), 1, 'same: ' . fc->stringify($_)
            for [ 1, 1 ], [ undef, undef ], [ [ 1, [2] ], [ 1, [2] ] ],
            [ { a => 1, b => [2] }, { b => [2], a => 1 } ],
            [ bless({ a => 1 }, 'A'), bless({ a => 1 }, 'A') ];

    is is_same(@$_), 0, 'not the same: ' . fc->stringify($_)
            for [ 1, '1' ], [ [1], 1 ], [ 1, [1] ], [ [1], [ 1, 2 ] ], [ [ 1, 2 ], [ 1, 3 ] ],
            [ [], {} ], [ { a => 1 }, { a => 2 } ], [ { a => undef }, { b => undef } ],
            [ { a => 1 }, { a => 1, b => 2 } ], [ { a => 1, b => 2 }, { a => 1 } ],
            [ {}, bless({}, 'A') ], [ bless({}, 'A'), {} ], [ bless({}, 'A'), bless({}, 'B') ];

    is is_same(nested(51), nested(51)), 1, 'compared up to 50 levels';
    is is_same(nested(52), nested(52)), 0, 'then given up';
};

sub My::Test::text_of ($char, $max) { fc->string(unit => fc->constant($char), max_length => $max) }

subtest iterator => sub {
    my ($it) = fc->sample(
        fc->iterator(fc->nat(9), min_length => 3, max_length => 3),
        seed     => 1,
        num_runs => 1
    );

    is fc->stringify($it), 'iterator(... 3 others)', 'nothing emitted yet';
    my $clone = fc->clone_if_needed($it);
    my @first = $it->next;

    is fc->stringify($it), "iterator($first[0],... 2 others)", 'one value';
    push @first, $it->next;
    is fc->stringify($it), "iterator($first[0],$first[1],... 1 other)", 'two values';
    push @first, $it->take(10);
    is scalar @first, 3, 'number of values';
    is [ $it->next ], [], 'nothing left';
    is fc->stringify($it), 'iterator(' . join(',', @first) . ')', 'all the values';
    is [ $clone->take(3) ], \@first, 'the clone emits the same values';

    my ($infinite) = fc->sample(
        fc->iterator(fc->nat(9), min_length => 9 ** 9 ** 9, no_history => 1),
        seed     => 1,
        num_runs => 1
    );

    is scalar(my @many = $infinite->take(5000)), 5000, 'infinite';
    is fc->stringify($infinite), 'iterator(# 5000 emitted)', 'no_history';
};

subtest 'stateful values' => sub {
    # Whatever a run does with a value, the next ones receive a fresh one
    my $stateful = fc->context;

    my %arbs = (
        context    => [ $stateful, sub ($v) { $v } ],
        tuple      => [ fc->tuple(fc->nat, $stateful), sub ($v) { $v->[1] } ],
        array      => [ fc->array($stateful, min_length => 1), sub ($v) { $v->[0] } ],
        record     => [ fc->record({ x => $stateful, y => fc->nat }), sub ($v) { $v->{x} } ],
        dictionary =>
            [ fc->dictionary(fc->string, $stateful, min_keys => 1), sub ($v) { (values %$v)[0] } ],
        oneof  => [ fc->oneof($stateful, $stateful), sub ($v) { $v } ],
        option => [
            fc->option($stateful, freq => 100),
            sub ($v) { $v // Test2::Tools::FastCheck::Context->new }
        ],
        limited => [ fc->limit_shrink(fc->tuple($stateful, fc->nat), 5), sub ($v) { $v->[0] } ],
        clone   => [ fc->clone($stateful, 2), sub ($v) { $v->[1] } ],
    );

    for my $name (sort keys %arbs) {
        my ($arb, $get) = @{ $arbs{$name} };
        my $reused = 0;

        my $details = fc->check(
            fc->property(
                $arb,
                fc->nat,
                sub ($v, $n) {
                    my $context = $get->($v);
                    ++$reused if $context->size;
                    $context->log('called');
                    $n < 3;
                }
            ),
            seed => 5
        );

        is $reused, 0, "$name: fresh values";
        is $details->{counterexample}[1], 3, "$name: shrunk";
        is $get->($details->{counterexample}[0])->size, 1,
           "$name: the counterexample has been left as is"
                if $name ne 'option';
    }

    like dies {
        fc->assert(
            fc->property(
                fc->context,
                fc->nat,
                sub ($c, $n) {
                    $c->log("n=$n");
                    $n < 3;
                }
            ),
            seed => 5
        )
    }, qr/^Counterexample: \[\{"logs"=>\["n=3"\]\},3\]$/m, 'logs of the context';
};

subtest 'cloner called in list context' => sub {
    my $arb = fc->constant(fc->set_clone_method([], sub { wantarray ? (1, 2) : [3] }));
    my ($f) = fc->sample(fc->func($arb), 1);
    my @output = $f->(0);
    is \@output, [ [3] ], 'one value';
};

done_testing;
