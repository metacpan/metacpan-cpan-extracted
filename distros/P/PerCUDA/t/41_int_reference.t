use v5.40;
use Test2::V0;
use lib 't/lib';
use PerCUDATest qw(:DEFAULT :reference);
use List::Util  qw(pairs);
use PerCUDA;

# Integer and single precision arithmetic of the perl engine against a model
# written in PerCUDATest from the documented semantics (Math::BigInt, no
# pack), over the edge values and a fixed-seed random set, in every mode.
# t/19_int_semantics.t pins single values; this checks whole tables.
# In mode 'fast' the model neither wraps, rounds nor saturates, as the POD says.

my $seed = test_seed(41);

my $INF = 9**9**9;
my $NAN = $INF - $INF;

my @INT_EDGE = (
    -2147483648, 2147483647,  0,         1,        -1,     65536, -65536,      16777215,
     16777216,   16777217,   -16777215, -16777217, 46341, -46341, 2147483646, -2147483647,
);

# float values reach the engine as single precision; 2**31 and -2**31-1
# are exact and rounded respectively
my @FLOAT_EDGE = (
    0, 1, -1, 0.5, -0.5, 65536, -65536, 16777215, 16777216, 16777217, -16777217, 2147483647, 2147483648,
    -2147483649, 1e10, -1e10, 1e19, -1e19, $INF, -$INF, $NAN, 3.4e38, -3.4e38, 1e-45, 1.1754944e-38, 0.1, 1.0000001,
     2.5,
);

my sub random_int () {
    return rand() < 0.5 ? int(rand(2**32)) - 2**31 : int(rand(40001)) - 20000;
}

# a random single precision bit pattern (nan, inf and subnormals included),
# or a value of moderate size
my sub random_float () {
    return rand() < 0.5 ? unpack('f', pack 'L', int rand 2**32) : (rand() - 0.5) * 10**(rand(10) - 4);
}

my sub cross (@lists) {
    my @tuples = ([]);
    for my $list (@lists) {
        @tuples = map {
            my $t = $_;
            map { [ @$t, $_ ] } @$list
        } @tuples;
    }
    return @tuples;
}

my @int_pairs   = cross(\@INT_EDGE,   \@INT_EDGE);
my @float_pairs = cross(\@FLOAT_EDGE, \@FLOAT_EDGE);
push @int_pairs,   map { [ random_int(),   random_int() ] } 1 .. 300;
push @float_pairs, map { [ random_float(), random_float() ] } 1 .. 300;
my @int_triples   = map { [ @$_, random_int() ] } @int_pairs;
my @float_triples = map { [ @$_, random_float() ] } @float_pairs;

# Each group: one kernel over tuples of inputs; the model gives the outputs.
my @GROUPS = (
    {
        name   => 'int + - * wrap at 32 bits',
        in     => [ a => 'i', b => 'i' ],
        out    => [ s => 'i', d => 'i', p => 'i', n => 'i' ],
        source => 'my $x = thread_index(); $s->[$x] = $a->[$x] + $b->[$x]; $d->[$x] = $a->[$x] - $b->[$x];'
            . ' $p->[$x] = $a->[$x] * $b->[$x]; $n->[$x] = -$a->[$x] - $b->[$x] * 3;',
        tuples => \@int_pairs,
        expect => sub ($m, $a, $b) {
            return (
                $m->{wrap}->($a + $b),
                $m->{wrap}->($a - $b),
                $m->{wrap}->(Math::BigInt->new($a) * $b),
                $m->{wrap}->(-$a - $b * 3)
            );
        },
    },
    {
        name   => 'int a*b+c wraps once, as the exact sum does',
        in     => [ a => 'i', b => 'i', c => 'i' ],
        out    => [ o => 'i', q => 'i' ],
        source => 'my $x = thread_index(); $o->[$x] = $a->[$x] * $b->[$x] + $c->[$x];'
            . ' $q->[$x] = $c->[$x] - $a->[$x] * $b->[$x];',
        tuples => \@int_triples,
        expect => sub ($m, $a, $b, $c) {
            my $product = Math::BigInt->new($a) * $b;
            return ($m->{wrap}->($product + $c), $m->{wrap}->(Math::BigInt->new($c) - $product));
        },
    },
    {
        name   => 'int / int is a single precision division, then saturated on a store',
        in     => [ a => 'i', b => 'i' ],
        out    => [ o => 'i', q => 'f' ],
        source => 'my $x = thread_index(); $o->[$x] = $a->[$x] / $b->[$x]; $q->[$x] = $a->[$x] / $b->[$x];',
        tuples => \@int_pairs,
        expect => sub ($m, $a, $b) {

            # the operands are converted to single precision first
            my ($fa, $fb) = ($m->{f32}->($a), $m->{f32}->($b));
            my $q = $fb == 0 ? ($fa == 0 ? $NAN : $fa < 0 ? -$INF : $INF) : $m->{f32}->($fa / $fb);
            return ($m->{f2i}->($q), $q);
        },
    },
    {
        name   => 'float + - * / and a*b+c round after every operation',
        in     => [ a => 'f', b => 'f', c => 'f' ],
        out    => [ s => 'f', d => 'f', p => 'f', q => 'f', f => 'f' ],
        source => 'my $x = thread_index(); $s->[$x] = $a->[$x] + $b->[$x]; $d->[$x] = $a->[$x] - $b->[$x];'
            . ' $p->[$x] = $a->[$x] * $b->[$x]; $q->[$x] = $a->[$x] / $b->[$x];'
            . ' $f->[$x] = $a->[$x] * $b->[$x] + $c->[$x];',
        tuples => \@float_triples,
        expect => sub ($m, $a, $b, $c) {
            my $f32      = $m->{f32};
            my $product  = $f32->($a * $b);
            my $quotient = $b == 0 ? ($a == 0 || $a != $a ? $NAN : $a < 0 ? -$INF : $INF) : $f32->($a / $b);
            return ($f32->($a + $b), $f32->($a - $b), $product, $quotient, $f32->($product + $c));
        },

        # the sign of an infinite quotient of a zero divisor depends on the sign of the zero
        skip_tuple => sub ($a, $b, $c) { $b == 0 && $a != 0 && $a == $a },
    },
    {
        name   => 'int % int takes the sign of the divisor; a zero divisor gives 0',
        in     => [ a => 'i', b => 'i' ],
        out    => [ o => 'i', q => 'i' ],
        source =>
            'my $x = thread_index(); $o->[$x] = $a->[$x] % $b->[$x]; $q->[$x] = $b->[$x] % ($a->[$x] - $a->[$x]);',
        tuples => \@int_pairs,
        expect => sub ($m, $a, $b) { return ($m->{wrap}->(ref_mod($a, $b)), 0) },
    },
    {
        name   => 'a float % an int converts the float to 64 bits first, saturating',
        in     => [ a => 'f', b => 'i' ],
        out    => [ o => 'i' ],
        source => 'my $x = thread_index(); $o->[$x] = $a->[$x] % $b->[$x];',
        tuples => [ cross(\@FLOAT_EDGE, [ 7, -7, 1, -1, 0, 65536, -2147483648, 2147483647 ]) ],

        # the 64-bit remainder is wrapped on a store in every mode (as t/37 pins)
        expect => sub ($m, $a, $b) { return ref_i32(ref_mod(ref_f2ll($a), $b)) },
    },
    {
        name   => 'an int % a float converts the float divisor to 64 bits first',
        in     => [ a => 'i', b => 'f' ],
        out    => [ o => 'i' ],
        source => 'my $x = thread_index(); $o->[$x] = $a->[$x] % $b->[$x];',
        tuples => [ cross([ 7, -7, 0, 1, -1, 2147483647, -2147483648 ], \@FLOAT_EDGE) ],
        expect => sub ($m, $a, $b) { return ref_i32(ref_mod($a, ref_f2ll($b))) },
    },
    {
        name   => 'stores of a float into an int array saturate, nan is 0',
        in     => [ a => 'f' ],
        out    => [ o => 'i', q => 'i' ],
        source => 'my $x = thread_index(); $o->[$x] = $a->[$x]; $q->[$x] = $a->[$x] * 2.0;',
        tuples => [ map { [$_] } @FLOAT_EDGE, map { random_float() } 1 .. 200 ],
        expect => sub ($m, $a) { return ($m->{f2i}->($a), $m->{f2i}->($m->{f32}->($a * 2))) },
    },
    {
        name => 'comparisons and ! with nan, && || ?: take nan as true',
        in   => [ a => 'f', b => 'f' ],
        out  => [
            eq  => 'i',
            ne  => 'i',
            lt  => 'i',
            le  => 'i',
            gt  => 'i',
            ge  => 'i',
            not => 'i',
            and => 'f',
            or  => 'f',
            t   => 'i'
        ],
        source => 'my $x = thread_index(); my $u = $a->[$x]; my $v = $b->[$x];'
            . ' $eq->[$x] = $u == $v; $ne->[$x] = $u != $v; $lt->[$x] = $u < $v; $le->[$x] = $u <= $v;'
            . ' $gt->[$x] = $u > $v; $ge->[$x] = $u >= $v; $not->[$x] = !$u; $and->[$x] = $u && $v;'
            . ' $or->[$x] = $u || $v; $t->[$x] = $u ? 1 : 2;',
        tuples => \@float_pairs,
        expect => sub ($m, $a, $b) {
            my $true = sub ($v) { return $v != 0 || $v != $v };    # nan is true
            return (
                ($a == $b    ? 1  : 0),
                ($a != $b    ? 1  : 0),
                ($a < $b     ? 1  : 0),
                ($a <= $b    ? 1  : 0),
                ($a > $b     ? 1  : 0),
                ($a >= $b    ? 1  : 0),
                ($true->($a) ? 0  : 1),
                ($true->($a) ? $b : $a),
                ($true->($a) ? $a : $b),
                ($true->($a) ? 1  : 2),
            );
        },
    },
);

my sub run_group ($mode, $group) {
    my @in     = pairs $group->{in}->@*;
    my @out    = pairs $group->{out}->@*;
    my $skip   = $group->{skip_tuple};
    my @tuples = grep { !($skip && $skip->(@$_)) } $group->{tuples}->@*;
    my $r      = PerCUDA->new(
        engine   => 'perl',
        mode     => $mode,
        argument => [ map { @$_ } @in, @out ],
        returns  => [ map { $_->[0] } @out ],
        size     => $in[0][0],
        source   => $group->{source},
    );
    my @inputs = map {
        my $k = $_;
        [ map { $_->[$k] } @tuples ]
    } 0 .. $#in;
    my @got = $r->run(@inputs, map { [] } @out);

    # compat and exact read float arrays as single precision; fast keeps the doubles
    my $model = ref_model($mode);
    my @bad;
    for my $i (0 .. $#tuples) {
        my @args = map { $in[$_][1] eq 'f' ? $model->{f32}->($tuples[$i][$_]) : $tuples[$i][$_] } 0 .. $#in;
        my @want = $group->{expect}->($model, @args);
        for my $k (0 .. $#out) {
            my ($g, $w) = ($got[$k][$i], $want[$k]);
            next if ref_canon($g) eq ref_canon($w);
            push @bad, sprintf '%s(%s): got %s, want %s', $out[$k][0], join(', ', map { ref_canon($_) } @args),
                ref_canon($g), ref_canon($w);
        }
    }
    return @bad;
}

for my $group (@GROUPS) {
    subtest $group->{name} => sub {
        for my $mode (qw(fast compat exact)) {
            my @bad = run_group($mode, $group);
            ok !@bad, "$mode: " . scalar($group->{tuples}->@*) . ' tuples'
                or diag join "\n", @bad[ 0 .. ($#bad < 9 ? $#bad : 9) ], scalar @bad . ' mismatches' . " (seed $seed)";
        }
    };
}

done_testing;
