package main;

use strict;
use warnings;
use Test2::V0;
use File::Spec ();
use FindBin    ();
use lib File::Spec->catdir( $FindBin::Bin, 'lib' );
use Fixture qw(read_rows error_matches);
use Math::BigInt;
use Math::RiceMath::Sequences qw(partitions_into distinct_partitions_into is_prime next_prime
    prev_prime primes_into nth_prime binomial_transform inverse_binomial_transform
    mobius_transform inverse_mobius_transform);

my @prefix = qw(partitions_into distinct_partitions_into primes_into);
my @scalar = qw(is_prime next_prime prev_prime nth_prime);
my @transform
    = qw(binomial_transform inverse_binomial_transform mobius_transform inverse_mobius_transform);
my %call;
for my $name (@prefix) {
    my $code = __PACKAGE__->can($name);
    $call{$name} = sub {
        my ($len) = @_;
        my @out = (0) x $len;
        $code->( \@out );
        return '[' . join( ',', @out ) . ']';
    };
}
for my $name (@scalar) { $call{$name} = __PACKAGE__->can($name) }
$call{is_prime} = sub { return is_prime( $_[0] ) ? 'true' : 'false' };
for my $name (@transform) {
    my $code = __PACKAGE__->can($name);
    $call{$name} = sub {
        my ( $text, $len ) = @_;
        $text =~ s/[\[\]]//gxms;
        my @a   = length $text ? split /,/xms, $text : ();
        my @out = (0) x $len;
        $code->( \@a, \@out );
        return '[' . join( ',', @out[ 0 .. $#a ] ) . ']';
    };
}
my $path     = File::Spec->catfile( $FindBin::Bin, 'fixtures', 'values.tsv' );
my $replayed = 0;

# Given generated rows, when the ports run, then exact values and error classes match Rust.
for my $row ( @{ read_rows($path) } ) {
    my $code = $call{ $row->{function} } or next;
    $replayed++;
    my $got   = eval { $code->( split /;/xms, $row->{args} ) };
    my $err   = $@;
    my $label = substr "$row->{function}($row->{args})", 0, 60;
    if ( defined $row->{error} ) {
        ok( error_matches( $row->{error}, $err ), "$label error" ) or diag("$err");
        next;
    }
    is( $err, q{},       "$label succeeds" );
    is( $got, $row->{o}, "$label exact" );
    is( $got, $row->{x}, "$label sympy" ) if defined $row->{x};
}
is( $replayed, 317, 'all eleven functions replayed' );

# Given Rust edge inputs, when called, then empty prefixes and strict neighbors agree.
for my $name (@prefix) { is( $call{$name}->(0), '[]', "$name empty" ) }
is( is_prime(1),   0,  'one is not prime' );
is( next_prime(7), 11, 'next prime is strictly greater' );
is( prev_prime(7), 5,  'previous prime is strictly less' );
ok( error_matches( 'InvalidInput:n', dies { nth_prime(0) } ), 'zero index refused' );

# Given an output tail, when each transform runs, then only the input prefix is written.
for my $name (@transform) {
    my $code = __PACKAGE__->can($name);
    my @out  = ( 9, 9, 99 );
    $code->( [ 3, -5 ], \@out );
    is( $out[2], 99, "$name tail preserved" );
    $code->( [], \@out );
    is( $out[2], 99, "$name empty preserves output" );
}
my $min = Math::BigInt->new(2)->bpow(127)->bneg;
ok( error_matches( 'Overflow', dies { inverse_binomial_transform( [ $min, 0 ], [ 0, 0 ] ) } ),
    'negation checked' );
ok( error_matches( 'Overflow', dies { mobius_transform( [ $min, 0 ], [ 0, 0 ] ) } ),
    'Moebius negation checked' );
ok( error_matches( 'InvalidInput:a', dies { binomial_transform( [ (0) x 129 ], [] ) } ),
    'validation order' );
done_testing;
1;
