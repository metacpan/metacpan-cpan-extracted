use v5.36;
use Test2::V0;
use List::Util qw(max sum0 uniq);
use Test2::Tools::FastCheck;
use Test2::Tools::FastCheck::Random;
use Test2::Tools::FastCheck::Random::XorShift128Plus;
use Test2::Tools::FastCheck::Value;

# Counterpart of test/{ComplexShrink,NoStackOverflowOnShrink,RecursiveStructures,GenerateAllValues}.spec.ts

my $seed = $ENV{FC_SEED} // int rand 2 ** 31;

note "seed: $seed (FC_SEED)";

sub minimal ($arbs, $predicate, @params) {
    my $details =
        fc->check(fc->property(@$arbs, $predicate), seed => $seed, num_runs => 5000, @params);
    is $details->{failed}, 1, 'fails';
    return @{ $details->{counterexample} // [] };
}

subtest 'integers linked by a relation' => sub {
    my $nat = fc->nat(1_000_000);

    is [
        minimal(
            [ $nat, $nat ],
            sub ($x, $y) {
                $x < 1000 || $y < 1000 || $y < $x || abs($x - $y) < 10 || $y - $x >= 1000;
            }
        )
    ],
       [ 1000, 1010 ], 'non-symmetric';

    is [
        sort { $a <=> $b } minimal(
            [ $nat, $nat ],
            sub ($x, $y) { $x < 1000 || $y < 1000 || abs($x - $y) < 10 || abs($x - $y) >= 1000 }
        )
    ],
       [ 1000, 1010 ], 'symmetric';
};

# From https://github.com/jlink/shrinking-challenge
subtest 'shrinking challenge' => sub {
    my $consecutive = sub (@values) {
        my @sorted = sort { $a <=> $b } @values;
        return !(grep { $sorted[$_] != $sorted[ $_ - 1 ] + 1 } 1 .. $#sorted)
                && grep { $_ == 0 } @sorted;
    };

    my ($distinct) = minimal([ fc->array(fc->integer) ], sub ($numbers) { uniq(@$numbers) < 3 });
    is scalar @$distinct, 3, 'distinct: length';
    ok $consecutive->(@$distinct), 'distinct: values' or diag fc->stringify($distinct);

    my ($union) = minimal(
        [ fc->array(fc->array(fc->integer)) ],
        sub ($ls) {
            uniq(map { @$_ } @$ls) < 5;
        }
    );

    ok $consecutive->(map { @$_ } @$union), 'large_union_list' or diag fc->stringify($union);

    my ($nested) = minimal(
        [ fc->array(fc->array(fc->constant(0))) ],
        sub ($ls) {
            sum0(map { scalar @$_ } @$ls) <= 10;
        }
    );

    is scalar(map { @$_ } @$nested), 11, 'nestedlists';

    my ($reverse) =
            minimal([ fc->array(fc->integer) ], sub ($numbers) { "@{[ reverse @$numbers ]}" eq "@$numbers" });
    is [ sort { $a <=> $b } map { abs } @$reverse ], [ 0, 1 ], 'reverse';
};

subtest 'recursive structures' => sub {
    my $depth;
    $depth = sub ($tree) {
        ref $tree ? 1 + max(map { $depth->($_) } @$tree) : 0;
    };

    my %trees = (
        letrec => fc->letrec(sub ($tie) {
            +{
                tree => fc->oneof(
                    { depth_size => 'small', with_cross_shrink => 1 },
                    $tie->('leaf'),
                    $tie->('node')
                ),
                node => fc->tuple($tie->('tree'), $tie->('tree')),
                leaf => fc->nat(20),
            };
        })->{tree},
        memo => do {
            my ($tree, $node);
            $node = fc->memo(sub ($n) {
                $n <= 1
                    ? fc->tuple(fc->nat(20), fc->nat(20))
                    : fc->tuple($tree->($n - 1), $tree->($n - 1));
            });

            $tree = fc->memo(sub ($n) {
                $n <= 1
                    ? fc->nat(20)
                    : fc->oneof({ with_cross_shrink => 1 }, fc->nat(20), $node->($n));
            });

            $tree->(4);
        },
    );

    for my $name (sort keys %trees) {
        my ($tree) = minimal([ $trees{$name} ], sub ($tree) { $depth->($tree) < 2 });
        is $depth->($tree), 2, "$name: smallest depth" or diag fc->stringify($tree);
    }
};

subtest 'very large values' => sub {
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $size             = 20_000;
    my $first            =
            sub ($arb, $value) { scalar(my @shrunk = $arb->shrink($value, undef)->take(40)->to_list) };
    my @booleans = (!!1) x $size;

    is $first->(fc->array(fc->boolean, max_length => $size), \@booleans), 40, 'array';
    ok $first->(fc->array(fc->boolean, min_length => $size), \@booleans), 'array, items only';
    ok $first->(fc->tuple(map { fc->boolean } 1 .. $size), \@booleans), 'tuple';
    ok $first->(fc->shuffled_subarray([ 1 .. $size ]), [ 1 .. $size ]), 'shuffled_subarray';

    my ($details) =
            fc->check(fc->property(My::InfiniteDepth->new($size), sub ($n) { 0 }), seed => $seed);
    is $details->{counterexample}, [-$size], 'very deep shrink';
    is $details->{num_shrinks}, $size, 'number of shrinks';
    is \@warnings, [], 'no deep recursion';
};

subtest 'all the values can be produced' => sub {
    my %expected = (
        boolean        => [ fc->boolean, 2 ],
        integer        => [ fc->integer(min => -5, max => 5), 11 ],
        'binary-ascii' =>
            [ fc->string(unit => 'binary-ascii', min_length => 1, max_length => 1), 128 ],
        'constant_from'     => [ fc->constant_from(1 .. 7), 7 ],
        'subarray'          => [ fc->subarray([ 1 .. 3 ]), 8 ],
        'shuffled_subarray' => [ fc->shuffled_subarray([ 1 .. 3 ]), 16 ],
    );

    for my $name (sort keys %expected) {
        my ($arb, $num) = @{ $expected{$name} };
        my %seen =
                map { fc->stringify($_) => 1 } fc->sample($arb, seed => $seed, num_runs => 3000);
        is scalar keys %seen, $num, $name;
    }
};

subtest wrappers => sub {
    is [ minimal([ fc->no_shrink(fc->nat) ], sub ($n) { 0 }) ],
       [ fc->sample(fc->nat, seed => $seed, num_runs => 1) ], 'no_shrink';
    my $details =
            fc->check(fc->property(fc->limit_shrink(fc->nat, 3), sub ($n) { $n < 100 }), seed => $seed);
    ok $details->{num_shrinks} <= 3, 'limit_shrink';
};

done_testing;

package My::InfiniteDepth;

use parent -norequire, 'Test2::Tools::FastCheck::Arbitrary';

sub new ($class, $max) { bless { max => $max }, $class }

sub generate ($self, $mrng, $bias) { Test2::Tools::FastCheck::Value->new(0) }

sub shrink ($self, $value, $context) {
    return Test2::Tools::FastCheck::Stream->nil if $value <= -$self->{max};
    return Test2::Tools::FastCheck::Stream->of(Test2::Tools::FastCheck::Value->new($value - 1));
}
