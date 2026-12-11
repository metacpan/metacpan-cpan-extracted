use v5.36;
use Test::More;
use Steriol::Exact;
use Math::BigInt;
use Math::BigRat;
use Math::BigFloat;

my $E = 'Steriol::Exact';

# --- the op table ------------------------------------------------------------
is(scalar @Steriol::Exact::OPS, 13, '13 operations');
my %want = (1 => 'arith1.plus', 2 => 'arith1.minus', 3 => 'arith1.times', 4 => 'arith1.divide',
    5 => 'arith1.power', 6 => 'arith1.root', 7 => 'arith1.unary_minus', 8 => 'arith1.abs',
    9 => 'nums1.pi', 10 => 'nums1.e', 11 => 'transc1.ln', 12 => 'transc1.exp', 13 => 'nums1.gamma');
is($Steriol::Exact::OP_BY_ID{$_}{name}, $want{$_}, "id $_ is $want{$_}") for sort { $a <=> $b } keys %want;

# --- rud1 syntax ----------------------------------------------------------------
my @show = (
    [ $E->sqrt(2),                                     'sqrt(2)' ],
    [ $E->plus($E->root(2, 3), 1),                     '2^(1/3) + 1' ],
    [ $E->pi,                                          'Pi' ],
    [ $E->e,                                           'exp(1)' ],
    [ $E->gamma,                                       'Euler' ],
    [ $E->ln(2),                                       'log(2)' ],
    [ $E->exp(Math::BigRat->new('1/2')),               'exp(1/2)' ],
    [ $E->times(3, $E->sqrt(5)),                       '3 * sqrt(5)' ],
    [ $E->minus(1, $E->sqrt(2)),                       '1 - sqrt(2)' ],
    [ $E->minus(1, $E->plus(2, $E->sqrt(2))),          '1 - (2 + sqrt(2))' ],
    [ $E->unary_minus($E->pi),                         '-Pi' ],
    [ $E->divide($E->pi, 4),                           'Pi / 4' ],
    [ $E->power($E->pi, 2),                            'Pi^2' ],
    [ $E->abs($E->minus(1, $E->pi)),                   'abs(1 - Pi)' ],
);
for my $s (@show) {
    is("$s->[0]", $s->[1], "as rud1: $s->[1]");
}

# --- approximation -------------------------------------------------------------
my @approx = (
    [ $E->sqrt(2),                 30, '1.41421356237309504880168872421' ],
    [ $E->pi,                      30, '3.14159265358979323846264338328' ],
    [ $E->e,                       30, '2.71828182845904523536028747135' ],
    [ $E->gamma,                   30, '0.577215664901532860606512090082' ],
    [ $E->ln(2),                   20, '0.69314718055994530942' ],
    [ $E->plus($E->root(2, 3), 1), 20, '2.2599210498948731648' ],
    [ $E->root(-8, 3),             10, '-2.000000000' ],
);
for my $a (@approx) {
    my $v = $a->[0]->approx($a->[1]);
    isa_ok($v, 'Math::BigFloat');
    is("$v", $a->[2], "approx($a->[1]) of $a->[0]");
}

# --- numeric use and validation --------------------------------------------------
eval { my $x = $E->sqrt(2) + 1 };
like($@, qr/\ASteriol::Exact: numeric use of the exact value sqrt\(2\) would lose exactness; call ->approx\(\$digits\)/,
    'numeric use croaks with a pointer to ->approx');
ok($E->pi ? 1 : 0, 'an exact value is true');
my @bad = (
    [ sub { $E->new('arith1.sin', 1) },           qr/unknown operation 'arith1\.sin'/ ],
    [ sub { $E->new('arith1.plus', 1) },          qr/takes at least 2 arguments, not 1/ ],
    [ sub { $E->new('arith1.minus', 1, 2, 3) },   qr/takes at most 2 arguments, not 3/ ],
    [ sub { $E->new('nums1.pi', 1) },             qr/takes at most 0 arguments, not 1/ ],
    [ sub { $E->new('arith1.abs', 'x') },         qr/argument 0 of arith1\.abs is not an integer/ ],
    [ sub { $E->new('arith1.abs', 0.5) },         qr/argument 0 of arith1\.abs is not an integer/ ],
    [ sub { $E->root(2, 1) },                     qr/the degree of arith1\.root is an integer of at least 2/ ],
    [ sub { $E->power(2, $E->pi) },               qr/the exponent of arith1\.power is an integer or a Math::BigRat/ ],
    [ sub { $E->pi->approx(0) },                  qr/->approx takes a positive whole number of digits/ ],
);
for my $b (@bad) {
    eval { $b->[0]->() };
    like($@, qr/\ASteriol::Exact: .*$b->[1]/, "refused: $b->[1]");
}
my $x = $E->new(6, 2, 2);
is($x->op, 'arith1.root', 'new by id');
is($x->op_id, 6, 'op_id');
is_deeply([ $x->args ], [ 2, 2 ], 'args');

done_testing;
