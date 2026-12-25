use v5.40;
use Test2::V0 '!float';
use lib 't/lib';
use PerCUDATest;
use PerCUDA;
use PerCUDA::Engine::Perl;
use Math::BigInt;

my sub runner ($engine, $type, %args) {
    return PerCUDA->new(
        engine   => $engine,
        argument => [ a => $type ],
        source   => 'my $x = thread_index(); $a->[$x] = 1;',
        %args
    );
}
my sub same ($p, $g) { return defined $p && defined $g ? ("$p" eq "$g" || $p == $g) : !defined $p && !defined $g }

srand 11;
my %data = (
    f => [ map { (rand(2) - 1) * 10**(rand(6) - 3) } 1 .. 300_000 ]
    ,    # more than 256 x 1024: threads fold several elements
    d => [ map { (rand(2) - 1) * 10**(rand(6) - 3) } 1 .. 50_000 ],
    i => [ map { int(rand(4e9) - 2e9) } 1 .. 50_000 ],    # sums beyond 32 bits
);

subtest 'reductions agree bit for bit between the engines' => sub {
    for my $type (sort keys %data) {
        my %result;
        for my $engine (both_engines()) {
            my $a = runner($engine, $type)->array($data{$type}, type => $type);
            $result{$engine} = [ $a->sum, $a->min, $a->max, $a->argmin->[0], $a->argmax->[0] ];
        }
        my $perl = $result{perl};
        my ($min_i) = sort { $data{$type}[$a] <=> $data{$type}[$b] || $a <=> $b } 0 .. $#{ $data{$type} };
        is $perl->[3], $min_i, "$type: argmin is the first minimum";
        if ($type eq 'i') {
            my $sum = 0;
            $sum += $_ for @{ $data{i} };
            is $perl->[0], $sum, 'int sum is exact (64-bit)';
        }
        else {
            my $sum = 0;
            $sum += $_ for @{ $data{$type} };
            ok abs($perl->[0] - $sum) <= 1e-3 * abs($sum) + 1e-2, "$type: sum is close to the exact sum";
        }
        next unless $result{gpu};
        ok same($result{gpu}[$_], $perl->[$_]), "$type: " . (qw(sum min max argmin argmax))[$_] . ' identical'
            for 0 .. 4;
    }
};

subtest 'reductions in every mode and on 2D arrays' => sub {
    my $grid = [ [ 3, 1, 4 ], [ 1, 5, 9 ], [ 2, 6, 5 ] ];
    for my $engine (both_engines()) {
        for my $mode (qw(fast compat exact)) {
            my $a = runner($engine, 'i', mode => $mode)->array($grid, type => 'i');
            is [ $a->sum, $a->min, $a->max ], [ 36, 1, 9 ], "$engine $mode: sum, min, max";
            is $a->argmin, [ 0, 1 ], "$engine $mode: argmin is the first minimum, outermost first";
            is $a->argmax, [ 1, 2 ], "$engine $mode: argmax";
        }
    }
};

subtest 'nan, empty arrays' => sub {
    my $nan = 9**9**9 / 9**9**9;
    for my $engine (both_engines()) {
        my $r = runner($engine, 'd', precision => 'double');
        my $a = $r->array([ $nan, 2, $nan, -1, 7 ], type => 'd');
        is [ $a->min, $a->max ],                             [ -1, 7 ], "$engine: min and max ignore nan";
        is $a->argmin,                                       [3],       "$engine: argmin skips nan";
        is "" . $r->array([ $nan, $nan ], type => 'd')->min, 'NaN',     "$engine: all nan gives nan";
        my $empty = $r->array(type => 'd', dims => [0]);
        is $empty->sum,    0,     "$engine: sum of nothing is 0";
        is $empty->min,    undef, "$engine: min of nothing is undef";
        is $empty->argmax, undef, "$engine: argmax of nothing is undef";
    }
};

# ---- sizes around the block structure ---------------------------------------

my $T     = $PerCUDA::Reduce::THREADS;
my $MB    = $PerCUDA::Reduce::MAX_BLOCKS;
my @SIZES = sort { $a <=> $b } keys %{
    {
        map { $_ => 1 } grep { $_ >= 0 } 0,
        1, 2, $T - 1, $T, $T + 1, 2 * $T - 1,
        2 * $T,
        2 * $T + 1,
        $T * $MB - 1,
        $T * $MB, $T * $MB + 1
    }
};

# A naive loop: the first element wins ties; nan loses to any number.
my sub naive_best ($values, $less) {
    my $best;
    for my $i (0 .. $#$values) {
        my $v = $values->[$i];
        $best = $i if !defined $best || $less->($v, $values->[$best]);
    }
    return $best;
}
my $LT = sub ($v, $b) { $v < $b || ($b != $b && $v == $v) };
my $GT = sub ($v, $b) { $v > $b || ($b != $b && $v == $v) };

# The float sum of the design written as a recursion: thread t folds the
# elements t, t + T * blocks, ... in order; a block folds its 256 threads, and
# a second launch folds the block results the same way; "empty" threads
# contribute nothing. $add rounds one addition.
my sub pairwise_sum ($values, $add) {
    my $fold_tree;
    $fold_tree = sub ($leaf, $i, $h) {    # the value of slot $i after the steps down to $h
        return $leaf->[$i] if $h >= @$leaf;
        my ($x, $y) = ($fold_tree->($leaf, $i, 2 * $h), $fold_tree->($leaf, $i + $h, 2 * $h));
        return $y // $x if !defined $x;
        return $x       if !defined $y;
        return $add->($x, $y);
    };
    my sub fold_launch ($items, $blocks) {
        my @out;
        for my $b (0 .. $blocks - 1) {
            my @leaf;
            for my $t (0 .. $T - 1) {
                my $acc;
                for (my $k = $b * $T + $t; $k < @$items; $k += $blocks * $T) {
                    $acc = defined $acc ? $add->($acc, $items->[$k]) : $items->[$k];
                }
                push @leaf, $acc;
            }
            push @out, $fold_tree->(\@leaf, 0, 1);
        }
        return \@out;
    }
    return 0 unless @$values;
    my $blocks = int((@$values + $T - 1) / $T);
    $blocks = $MB if $blocks > $MB;
    return fold_launch(fold_launch($values, $blocks), 1)->[0];
}

my sub f32 ($v) { unpack 'f', pack 'f', $v }
my $ADD32 = sub ($x, $y) { f32($x + $y) };
my $ADD64 = sub ($x, $y) { $x + $y };

subtest 'sizes around the block structure, against naive loops' => sub {
    my $seed = $ENV{PERCUDA_TEST_SEED} // 17;
    srand $seed;
    my $r = runner('perl', 'i');
    for my $n (@SIZES) {
        my @v   = map { int(rand(7)) - 3 } 1 .. $n;    # few distinct values: many ties
        my $a   = $n ? $r->array([@v], type => 'i') : $r->array(type => 'i', dims => [0]);
        my $sum = 0;
        $sum += $_ for @v;
        my ($min, $max) = $n ? (naive_best(\@v, $LT), naive_best(\@v, $GT)) : ();
        is $a->sum, $sum, "n=$n: sum" or diag "seed $seed";
        if ($n) {
            is [ $a->min, $a->max ], [ $v[$min], $v[$max] ], "n=$n: min and max";
            is [ $a->argmin->[0], $a->argmax->[0] ], [ $min, $max ], "n=$n: argmin and argmax are the first extremes"
                or diag "seed $seed";
        }
        else {
            is [ $a->min, $a->max, $a->argmin, $a->argmax ], [ undef, undef, undef, undef ], 'n=0: nothing';
        }
    }
};

subtest 'float sums against the pairwise model' => sub {
    my $seed = $ENV{PERCUDA_TEST_SEED} // 19;
    srand $seed;
    for my $type (qw(f d)) {
        my $r = runner('perl', $type, $type eq 'd' ? (precision => 'double') : ());
        for my $n (grep { $_ } @SIZES) {

            # a wide range of magnitudes, so that the order of the additions shows
            my @v = map { (rand(2) - 1) * 10**(rand(8) - 4) } 1 .. $n;
            @v = map { f32($_) } @v if $type eq 'f';
            my $want = pairwise_sum(\@v, $type eq 'f' ? $ADD32 : $ADD64);
            my $got  = $r->array([@v], type => $type)->sum;
            is sprintf('%.17g', $got), sprintf('%.17g', $want), "$type n=$n: sum follows the fixed tree (seed $seed)";
        }
    }
};

subtest 'min, max and their indexes with special values' => sub {
    my $inf   = 9**9**9;
    my $nan   = $inf - $inf;
    my @cases = (
        [ 'nan first',           [ $nan, 3,    1, 2 ] ],
        [ 'nan last',            [  3,   1,    2, $nan ] ],
        [ 'nan between',         [  3,   $nan, 1, $nan, 2 ] ],
        [ 'signed zeros',        [  0.0, -0.0, 0.0 ] ],
        [ 'negative zero first', [ -0.0, 0.0 ] ],
        [ 'infinities',          [  1,   $inf, -$inf, $inf, -$inf ] ],
        [ 'inf and nan',         [ $nan, $inf, $nan,  -$inf ] ],
        [ 'all nan',             [ $nan, $nan, $nan ] ],
        [ 'single nan',          [$nan] ],
        [ 'ties',                [ 2, 1, 1, 3, 3, 1 ] ],
    );
    my sub show ($v) { return defined $v ? ($v != $v ? 'nan' : sprintf '%g', $v) : 'undef' }
    for my $c (@cases) {
        my ($name, $v) = @$c;
        my ($lo, $hi)  = (naive_best($v, $LT), naive_best($v, $GT));
        my $r = runner('perl', 'd', precision => 'double');
        my $a = $r->array([@$v], type => 'd');
        is [ show($a->min), show($a->max) ], [ show($v->[$lo]), show($v->[$hi]) ], "$name: min and max";
        is [ $a->argmin->[0], $a->argmax->[0] ], [ $lo, $hi ], "$name: argmin and argmax";
    }
    my $r    = runner('perl', 'f');
    my $grid = $r->array([ [ 5, 2, 2 ], [ 7, 2, 9 ] ], type => 'f');
    is [ $grid->argmin, $grid->argmax, $grid->sum ], [ [ 0, 1 ], [ 1, 2 ], 27 ],
        '2D: indexes outermost first, ties to the first';
    my $cube = $r->array(
        [
            map {
                [ map { [ $_, $_ + 1 ] } 0 .. 2 ]
            } 0 .. 1
        ],
        type => 'f'
    );
    is [ $cube->argmax, $cube->argmin ], [ [ 0, 2, 1 ], [ 0, 0, 0 ] ], '3D: first maximum and minimum cells';
};

subtest 'random: the engines and the modes agree' => sub {
    my $kernel = 'my ($x, $y) = thread_index(); $out->[$x][$y] = random($seed, $x, $y);';
    my %result;
    for my $engine (both_engines()) {
        for my $precision (qw(single double)) {
            for my $mode (qw(fast compat exact)) {
                my $r = PerCUDA->new(
                    engine    => $engine,
                    mode      => $mode,
                    precision => $precision,
                    argument  => [ out => $precision eq 'single' ? 'f' : 'd', seed => 'i' ],
                    returns   => ['out'],
                    source    => $kernel,
                );
                $result{$engine}{$precision}{$mode} =
                    [ map { @$_ } @{ $r->run([ map { [ (0) x 200 ] } 1 .. 200 ], 42) } ];
            }
        }
    }
    for my $precision (qw(single double)) {
        my $ref = $result{perl}{$precision}{compat};
        for my $engine (sort keys %result) {
            for my $mode (qw(fast compat exact)) {
                is $result{$engine}{$precision}{$mode}, $ref, "$precision: $engine $mode gives the same numbers";
            }
        }

        # the one statistical sanity check: a gross bias fails it
        my $n = @$ref;
        ok !grep({ $_ < 0 || $_ >= 1 } @$ref), "$precision: in [0, 1)";
        my @bins = (0) x 16;
        $bins[ $_ < 0 ? 0 : $_ >= 1 ? 15 : int($_ * 16) ]++ for @$ref;
        my $chi2 = 0;
        $chi2 += ($_ - $n / 16)**2 / ($n / 16) for @bins;
        ok $chi2 < 40, "$precision: chi-square over 16 bins $chi2 (15 degrees of freedom)";
    }
    like dies {
        PerCUDA->new(
            engine   => 'perl',
            argument => [ o => 'f' ],
            source   => 'my $x = thread_index(); $o->[$x] = random();'
        )
    }, qr/random takes 1 to 4 arguments/, 'random needs a seed';
};

# The generator against an independent model: Math::BigInt arithmetic on the
# published constants of triple32 (Chris Wellons, hash-prospector):
#   x ^= x >> 17; x *= 0xed5ad4bb; x ^= x >> 11; x *= 0xac4c1b51;
#   x ^= x >> 15; x *= 0x31848bab; x ^= x >> 14
my $M32 = Math::BigInt->new(2)->bpow(32);

my sub big_mul ($u, $v) { return Math::BigInt->new($u)->bmul($v)->bmod($M32)->numify }

my sub big_triple32 ($x) {
    my sub shr_xor ($v, $s) { return Math::BigInt->new($v)->bxor(Math::BigInt->new($v)->brsft($s))->numify }
    $x = shr_xor($x, 17);
    $x = big_mul($x, 0xed5ad4bb);
    $x = shr_xor($x, 11);
    $x = big_mul($x, 0xac4c1b51);
    $x = shr_xor($x, 15);
    $x = big_mul($x, 0x31848bab);
    return shr_xor($x, 14);
}

# a key as the generator takes it: truncated toward zero, modulo 2**32
my sub big_key ($k) { return Math::BigInt->new(sprintf '%.0f', int $k)->bmod($M32)->numify }

my sub big_hash (@keys) {
    my $h = big_triple32((0x9e3779b9 + @keys) % 2**32);
    $h = big_triple32($h ^ big_key($_)) for @keys;
    return $h;
}

subtest '_mul32 is the product modulo 2**32 for any 32-bit operands' => sub {
    my @edge = (0, 1, 2, 0xFFFF, 0x10000, 0x10001, 0x7FFFFFFF, 0x80000000, 0x80000001, 0xFFFFFFFE, 0xFFFFFFFF);
    my @bad;
    for my $u (@edge) {
        for my $v (@edge) {
            my ($got, $want) = (PerCUDA::Runtime::_mul32($u, $v), big_mul($u, $v));
            push @bad, "$u * $v: got $got, want $want" if $got != $want;
        }
    }
    my $seed = $ENV{PERCUDA_TEST_SEED} // 13;
    srand $seed;
    for (1 .. 3000) {
        my ($u, $v) = map { int rand 2**32 } 1, 2;
        my ($got, $want) = (PerCUDA::Runtime::_mul32($u, $v), big_mul($u, $v));
        push @bad, "$u * $v: got $got, want $want (seed $seed)" if $got != $want;
    }
    is scalar(@bad), 0, 'no difference from Math::BigInt' or diag join "\n", @bad[ 0 .. ($#bad < 4 ? $#bad : 4) ];
};

subtest '_mix is triple32' => sub {
    my $seed = $ENV{PERCUDA_TEST_SEED} // 13;
    srand $seed;
    my @in  = (0, 1, 2, 0x7FFFFFFF, 0x80000000, 0xFFFFFFFF, 0x9e3779b9, map { int rand 2**32 } 1 .. 500);
    my @bad = grep { PerCUDA::Runtime::_mix($_) != big_triple32($_) } @in;
    is scalar(@bad), 0, "_mix equals the published triple32 (seed $seed)"
        or diag "@bad[ 0 .. ($#bad < 4 ? $#bad : 4) ]";
};

subtest '_hash: known answers for integer, negative and float keys' => sub {

    # Computed with the BigInt model above; the GPU's percuda_random_* must give the same.
    my @keys = (
        [ 0],          [ 1],          [-1],         [42],               [ 42, 0, 0 ], [ 42, 199, 3 ],
        [-7],          [-2147483648], [2147483647], [ 4294967296 + 5 ], [1.5],        [-1.5],
        [ -2.7, 3.9 ], [ 7, 1e10 ]
    );
    my @bad;
    for my $k (@keys) {
        my ($got, $want) = (PerCUDA::Runtime::_hash(@$k), big_hash(@$k));
        push @bad, "[@$k]: got $got, want $want" if $got != $want;
    }
    is scalar(@bad), 0, 'every key list agrees with the model' or diag join "\n", @bad;
    my @known = (
        [ [0],                2255095836 ],
        [ [1],                593334659 ],
        [ [-1],               3797557740 ],
        [ [42],               1435210482 ],
        [ [ 42, 199, 3 ],     4180836364 ],
        [ [ -2.7, 3.9 ],      144837224 ],
        [ [ 7, 1e10 ],        3915854839 ],
        [ [ 4294967296 + 5 ], 2139556565 ],
    );
    is PerCUDA::Runtime::_hash(@{ $_->[0] }), $_->[1], 'hash of (' . join(', ', @{ $_->[0] }) . ')' for @known;
    is PerCUDA::Runtime::_hash(-1.5),         PerCUDA::Runtime::_hash(-1),        'a float key truncates toward zero';
    is PerCUDA::Runtime::_hash( 1.5),         PerCUDA::Runtime::_hash( 1),        'a positive float key truncates';
    is PerCUDA::Runtime::_hash(-1),           PerCUDA::Runtime::_hash(2**32 - 1), 'a negative key wraps modulo 2**32';
    isnt PerCUDA::Runtime::_hash(1, 2),       PerCUDA::Runtime::_hash(2, 1),      'the order of the keys matters';
};

done_testing;
