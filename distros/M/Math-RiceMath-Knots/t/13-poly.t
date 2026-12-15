package main;

use strict;
use warnings;
use Test2::V0;
use File::Spec ();
use FindBin    ();
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";
use Fixture;
use Math::RiceMath::Knots qw(LaurentPoly Poly2);

sub error_is {
    my ( $code, $kind ) = @_;
    my $e = dies { $code->() };
    ok( Fixture::error_ok( $kind, $e ), $kind );
    return;
}

# Given generated polynomial values, when rebuilt, then every stored coefficient agrees.
my $rows     = Fixture::read_file( File::Spec->catfile( $FindBin::Bin, 'fixtures', 'exact.tsv' ) );
my $replayed = 0;
my %polynomial = map { $_ => 1 }
    qw(kauffman_bracket jones_polynomial alexander_polynomial conway_polynomial homfly_polynomial);
for my $r ( @{$rows} ) {
    next if defined $r->{error};
    next if !$polynomial{ $r->{function} };
    my @c = split m{;}xms, $r->{o};
    if ( $r->{function} eq 'homfly_polynomial' ) {
        my ( $v, $z, $vn, $zn ) = splice @c, 0, 4;
        my $p = Poly2->new;
        for my $i ( 0 .. $vn - 1 ) {
            for my $j ( 0 .. $zn - 1 ) {
                $p->add_term( $c[ $i * $zn + $j ], $v + $i, $z + $j );
            }
        }
        my @got;
        for my $i ( 0 .. $vn - 1 ) {
            push @got, map { $p->coefficient( $v + $i, $z + $_ ) } 0 .. $zn - 1;
        }
        is( \@got, \@c, $r->{case} );
    }
    else {
        my $low = shift @c;
        my $p   = LaurentPoly->new( $low, \@c );
        is( [ map { $p->coefficient( $low + $_ ) } 0 .. $#c ], \@c, $r->{case} );
        is( $p->checked_mul( LaurentPoly->one ),               $p,  'multiplicative identity' );
    }
    $replayed++;
}
ok( $replayed > 0, "replayed $replayed polynomial value rows; zero poly function rows" );

# Given the Rust arithmetic examples, when operated on, then exact values and bounds agree.
subtest 'Laurent arithmetic' => sub {
    my $a = LaurentPoly->from_coefficients( -1, [ 1, -1, 1 ] );
    my $b = LaurentPoly->new( 0, [ 0, 2 ] );
    is( $a->checked_add($b)->coefficients, [ 1, -1, 3 ], 'add' );
    ok( $a->checked_sub($a)->is_zero, 'subtract' );
    is( $a->checked_mul($b),                 LaurentPoly->new( 0, [ 2, -2, 2 ] ), 'multiply' );
    is( $a->checked_scale(-3)->coefficients, [ -3, 3, -3 ],                       'scale' );
    is( $a->shifted(2)->low_exponent,        1,                                   'shift' );
    is( $a->high_exponent,                   1,                                   'high' );
    is( $a->coefficient(7),                  0,                                   'absent power' );
    is( "@{[$a->evaluate(-1)]}",             '-3', 'negative power evaluation' );
    is( "@{[$b->evaluate(3)]}",              '6',  'positive evaluation' );
    error_is( sub { $a->evaluate(2) }, 'InvalidInput:t' );
    is( LaurentPoly->new( 3, [ 0, 0, 5, 0 ] ), LaurentPoly->monomial( 5, 5 ), 'trim' );
    ok( LaurentPoly->monomial( 0, 9 )->is_zero, 'zero monomial' );
    is( LaurentPoly->new->low_exponent,   undef, 'zero has no low bound' );
    is( LaurentPoly->zero->high_exponent, undef, 'zero has no high bound' );
    is( LaurentPoly->zero->coefficients,  [],    'zero coefficients' );
};

# Given limits and overflow inputs, when checked, then Rust error variants are thrown.
subtest 'Laurent limits and exact integers' => sub {
    my $big = LaurentPoly->monomial( '9223372036854775807', 0 );
    error_is( sub { $big->checked_add($big) }, 'NoValue' );
    error_is( sub { $big->checked_scale(2) },  'NoValue' );
    error_is( sub { $big->checked_mul($big) }, 'NoValue' );
    my $min = LaurentPoly->monomial( '-9223372036854775808', 0 );
    is( $min->coefficient(0), '-9223372036854775808', 'inclusive signed minimum' );
    error_is( sub { LaurentPoly->monomial( '9223372036854775808', 0 ) },  'NoValue' );
    error_is( sub { LaurentPoly->monomial( '-9223372036854775809', 0 ) }, 'NoValue' );
    error_is( sub { LaurentPoly->new( 0, ['9223372036854775808'] ) }, 'InvalidInput:coefficients' );
    error_is( sub { $min->checked_sub($min) },                        'NoValue' );
    error_is( sub { LaurentPoly->new( 0, [ (1) x 129 ] ) },           'InvalidInput:coefficients' );
    my $full = LaurentPoly->new( -64, [ (1) x 128 ] );
    is( $full->high_exponent, 63, 'inclusive capacity' );
    error_is( sub { $full->checked_mul($full) },                                        'NoValue' );
    error_is( sub { LaurentPoly->one->checked_add( LaurentPoly->monomial( 1, 200 ) ) }, 'NoValue' );
    error_is( sub { LaurentPoly->one->checked_add( LaurentPoly->monomial( 1, 256 ) ) }, 'NoValue' );
    error_is( sub { LaurentPoly->monomial( 1, 2147483647 )->shifted(1) },               'NoValue' );
    error_is( sub { LaurentPoly->new( 2147483647, [ 1, 1 ] ) }, 'InvalidInput:coefficients' );
    is( LaurentPoly->new( 2147483646, [ 0, 7 ] )->low_exponent, 2147483647, 'trim before bounds' );
    is( "@{[$big->evaluate(2)]}", '9223372036854775807',                    'exact i64' );
    is( "@{[LaurentPoly->monomial(1, 100)->evaluate(2)]}",
        '1267650600228229401496703205376',
        'exact i128'
    );
    error_is( sub { LaurentPoly->monomial( 1, 127 )->evaluate(2) }, 'NoValue' );
};

# Given both exponent windows, when terms are added, then bounds and atomic errors agree.
subtest 'Poly2' => sub {
    my $p = Poly2->new;
    ok( $p->is_zero, 'zero' );
    is( $p->v_range, undef, 'empty v range' );
    is( $p->z_range, undef, 'empty z range' );
    $p->add_term(  2,  3, -1 );
    $p->add_term( -1, -2,  4 );
    is( $p->v_range,                                        [ -2, 3 ], 'v range' );
    is( $p->z_range,                                        [ -1, 4 ], 'z range' );
    is( $p->checked_add( Poly2->one )->coefficient( 0, 0 ), 1,         'add' );
    is( $p->coefficient( 0, 0 ),                            0, 'addition leaves input intact' );

    for my $pair ( [ -33, 0 ], [ 32, 0 ], [ 0, -13 ], [ 0, 20 ] ) {
        error_is( sub { $p->add_term( 1, @{$pair} ) }, 'NoValue' );
        is( $p->coefficient( @{$pair} ), 0, 'outside coefficient' );
        ok( lives { $p->add_term( 0, @{$pair} ) }, 'zero term ignores window' );
    }
    $p->add_term( 1, -32, -12 );
    $p->add_term( 1,  31,  19 );
    is( $p->v_range, [ -32, 31 ], 'inclusive v window' );
    is( $p->z_range, [ -12, 19 ], 'inclusive z window' );
    error_is( sub { $p->add_term( '9223372036854775807', 3, -1 ) }, 'NoValue' );
    is( $p->coefficient( 3, -1 ), 2, 'overflow leaves term intact' );
    my $big = Poly2->zero;
    $big->add_term( '9223372036854775807', 0, 0 );
    error_is( sub { $big->checked_add( Poly2->one ) }, 'NoValue' );
};

done_testing;
1;
