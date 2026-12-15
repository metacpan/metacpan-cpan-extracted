package main;

use 5.020;
use strict;
use warnings;

BEGIN {
    if ( !eval { require Test2::V0; 1 } ) {
        require Test::More;
        Test::More::plan( skip_all => 'Test2::V0 is not installed' );
    }
    Test2::V0->import;
}
use FindBin qw($Bin);
use lib "$Bin/lib";
use Fixture                         qw(read_fixture num opt same_error_kind);
use Math::RiceMath::EllipticModular ();
use Math::RiceMath::EllipticModular::Complex;
use Math::RiceMath::EllipticModular::Error;

my $C   = 'Math::RiceMath::EllipticModular::Complex';
my $E   = 'Math::RiceMath::EllipticModular::Error';
my $PI  = 4 * atan2 1, 1;
my $fix = "$Bin/fixtures";
my $NZ  = -1 / ( 9**9**9 );
my $nan = 9**9**9 - 9**9**9;

sub close_to {
    my ( $got, $want, $tol ) = @_;
    my $scale = $want->abs;
    $scale = 1 if $scale < 1;
    return Fixture::within( $got->sub($want)->abs, $tol * $scale );
}

# Given the fixture files, when read, then the row counts equal the Rust files.
for my $case ( [ 'reduce.tsv', 44 ], [ 'reduce_f32.tsv', 44 ], [ 'values.tsv', 1613 ] ) {
    my $rows = read_fixture("$fix/$case->[0]");
    is scalar @{$rows}, $case->[1], "$case->[0] has $case->[1] rows";
}

# Given the fixture rows, when the function column is read, then no row is a Complex method.
my $values = read_fixture("$fix/values.tsv");
is [ grep { $_->{function} =~ /\A(?:conj|abs|arg|exp|ln|sqrt)\z/x } @{$values} ], [],
    'no fixture row names a Complex method (0 replayed rows)';
is num('inf'), 9**9**9, 'inf parses';
ok num('nan') != num('nan'), 'nan parses';
is opt('-'), undef, 'dash is none';

# Given the Rust unit test arithmetic, when run, then the results agree.
my ( $p, $b ) = ( $C->new( 1, 2 ), $C->new( 3, -4 ) );
my $a = $p;
is $a->add($b)->eq_exact( $C->new( 4,  -2 ) ), 1, 'add';
is $a->sub($b)->eq_exact( $C->new( -2,  6 ) ), 1, 'sub';
is $a->mul($b)->eq_exact( $C->new( 11,  2 ) ), 1, 'mul';
ok close_to( $a->div($b), $C->new( -0.2, 0.4 ), 4e-16 ), 'div';
ok close_to( $C->new( 1, 1 )->div( $C->new( 1e-300, 1e300 ) ), $C->new( 1e-300, -1e-300 ), 4e-16 ),
    'div scaled edge input';
is $a->neg->eq_exact( $C->new( -1, -2 ) ),        1,  'neg';
is $a->conj->eq_exact( $C->new( 1, -2 ) ),        1,  'conj';
is $a->scale(2)->eq_exact( $C->new( 2, 4 ) ),     1,  'scale';
is $b->norm_sqr,                                  25, 'norm_sqr';
is $b->abs,                                       5,  'abs';
is $C->i->mul( $C->i )->eq_exact( $C->one->neg ), 1,  'i * i = -1';
is $C->from_real(2)->eq_exact( $C->new( 2, 0 ) ), 1,  'from_real';
is $C->zero->eq_exact( $C->new( 0, 0 ) ),         1,  'zero';
is $C->new( $nan, 0 )->is_finite,                 0,  'NaN is not finite';
is $a->is_finite,                                 1,  'finite';
is $C->new( 9**9**9, 0 )->is_finite,              0,  'inf is not finite';

# Given the Rust unit test exp, ln and sqrt, when run, then the results agree.
ok close_to( $C->new( 0,  $PI )->exp, $C->new( -1, 0 ),   4e-16 ), 'exp';
ok close_to( $C->new( -1, 0 )->ln,    $C->new(  0, $PI ), 4e-16 ), 'ln';
is $C->new( 0, 2 )->arg, $PI / 2, 'arg';
ok close_to( $C->new( -3,  4 )->sqrt, $C->new( 1,  2 ), 4e-16 ), 'sqrt upper half plane';
ok close_to( $C->new( 3,  -4 )->sqrt, $C->new( 2, -1 ), 4e-16 ), 'sqrt right half plane';
is $C->new( -4, 0 )->sqrt->eq_exact( $C->new( 0, 2 ) ),    1, 'sqrt on the cut, +0';
is $C->new( -4, $NZ )->sqrt->eq_exact( $C->new( 0, -2 ) ), 1, 'sqrt on the cut, -0';
is $C->new(  0, 0 )->sqrt->eq_exact( $C->zero ),           1, 'sqrt of zero';
is $C->zero->ln->re, -9**9**9, 'ln of zero is -inf';
my $w = $C->new( 0.3, -1.7 );
ok close_to( $w->ln->exp,               $w, 8e-16 ), 'exp(ln w) = w';
ok close_to( $w->sqrt->mul( $w->sqrt ), $w, 8e-16 ), 'sqrt(w)^2 = w';

# Given an error, when thrown, then the class and the Rust Display text agree.
my %text = (
    InvalidInput  => [ 'invalid input m: m is NaN',      name   => 'm', reason => 'm is NaN' ],
    Unsupported   => [ 'unsupported input q: too large', name   => 'q', reason => 'too large' ],
    NoValue       => [ 'no value: pole',                 reason => 'pole' ],
    NoConvergence => [ 'no convergence: agm',            reason => 'agm' ],
);
for my $kind ( sort keys %text ) {
    my ( $want, @field ) = @{ $text{$kind} };
    my $class = "${E}::$kind";
    my $err   = eval { $class->throw(@field); 1 } ? undef : $@;
    isa_ok $err, [ $class, $E ], "$kind is thrown";
    is "$err",        $want, "$kind text";
    is $err->kind,    $kind, "$kind kind";
    is $err->message, $want, "$kind message";
}
my $invalid = "${E}::InvalidInput"->new( name => 'm', reason => 'x' );
ok same_error_kind( 'InvalidInput:m',  $invalid ), 'error field matches the class and the name';
ok !same_error_kind( 'InvalidInput:q', $invalid ), 'error field with another name differs';
ok !same_error_kind( 'NoValue',        $invalid ), 'error field with another class differs';

done_testing;

1;
