package main;
use strict;
use warnings;
use Test2::V0;
use FindBin    ();
use File::Spec ();
use lib "$FindBin::Bin/lib";
use Fixture ();
use Math::RiceMath::Padic::Padic;
use Math::RiceMath::Padic::Arith qw(add sub_ neg mul div inverse pow);

my $P = 'Math::RiceMath::Padic::Padic';

# A fixture value 'v:u:r' or 'v:u:r@q' (prime q instead of the row prime).
sub value {
    my ( $p,    $text ) = @_;
    my ( $body, $q )    = split /@/msx, $text, 2;
    my ( $v,    $u, $r ) = split /:/msx, $body;
    return $P->new( $q // $p, $v, $u, $r );
}

sub show {
    my ($x) = @_;
    return join q{:}, $x->valuation, $x->unit, $x->precision;
}

my %op = (
    add     => sub { show( add( value( $_[0], $_[1][0] ), value( $_[0], $_[1][1] ) ) ) },
    sub     => sub { show( sub_( value( $_[0], $_[1][0] ), value( $_[0], $_[1][1] ) ) ) },
    neg     => sub { show( neg( value( $_[0], $_[1][0] ) ) ) },
    mul     => sub { show( mul( value( $_[0], $_[1][0] ), value( $_[0], $_[1][1] ) ) ) },
    div     => sub { show( div( value( $_[0], $_[1][0] ), value( $_[0], $_[1][1] ) ) ) },
    inverse => sub { show( inverse( value( $_[0], $_[1][0] ) ) ) },
    pow     => sub { show( pow( value( $_[0], $_[1][0] ), $_[1][1] ) ) },
);
my %want
    = ( add => 140, sub => 140, neg => 112, mul => 140, div => 140, inverse => 112, pow => 672 );

my $rows = Fixture::read_rows( File::Spec->catfile( $FindBin::Bin, 'fixtures', 'exact.tsv' ) );
my ( %count, %bad, $total );
for my $row ( @{$rows} ) {
    my $f = $op{ $row->{function} } or next;
    $count{ $row->{function} }++;
    $total++;
    my @args = Fixture::fields( $row->{args} );
    my $got  = eval { $f->( $row->{p}, \@args ) };
    my $err  = $@;
    my $ok
        = defined $row->{error} ? Fixture::error_ok( $row->{error}, $err )
        : defined $got          ? $got eq $row->{o}
        :                         0;
    $bad{ $row->{function} }++ if !$ok;
}
for my $name ( sort keys %want ) {
    is( $count{$name},    $want{$name}, "$name has $want{$name} rows" );
    is( $bad{$name} // 0, 0,            "$name: every row matches" );
}
diag("replayed $total rows");

my $MAXV = $P->can('MAX_VALUATION')->();

subtest 'edge inputs of the Rust tests' => sub {
    my $one = $P->new( 2, 0, 1, 62 );
    is( pow( $one, '-9223372036854775808' ), $one, 'pow with i64::MIN' );
    is( pow( $one, 1_000_000_000_000 ),      $one, 'pow with a large exponent' );
    my $x    = $P->new( 3, -2, 2, 4 );
    my $zero = $P->zero( 3, -1 );
    is( add( $x, $zero ),   $P->new( 3, -2, 2, 1 ), 'add keeps the absolute precision' );
    is( add( $x, neg($x) ), $P->zero( 3, 2 ),       'cancellation' );
    is( dies { pow( $zero, 0 ) }->kind,                   'NoValue', 'zero to the power 0' );
    is( dies { pow( $x, '-9223372036854775808' ) }->kind, 'NoValue', 'valuation too large' );
    my $big = $P->new( 3, $MAXV - 1, 1, 2 );
    is( dies { mul( $big, $big ) }->kind, 'NoValue', 'mul valuation too large' );
    my $other = $P->zero( 5, 0 );

    for my $f ( \&add, \&sub_, \&mul, \&div ) {
        my $e = dies { $f->( $big, $other ) };
        is( [ $e->kind, $e->name ], [ 'InvalidInput', 'b' ], 'different primes' );
    }
    is( dies { inverse($zero) }->kind,   'NoValue', 'inverse of a zero' );
    is( dies { div( $x, $zero ) }->kind, 'NoValue', 'division by a zero' );
    is( neg( neg($x) ),                  $x,        'neg twice' );
};

done_testing;

1;
