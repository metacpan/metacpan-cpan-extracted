#!/usr/bin/env perl
use strict;
use warnings;

use FindBin qw($Bin);
use lib "$Bin/../lib";
use Math::RiceMath::Unitary qw(rx ry kron zyz_angles canonical_gate weyl_coordinates cnot_count);

sub fmt {
    my @values = @_;
    return join q{ }, map { sprintf '%.6f', $_ } @values;
}

# 1. A one-qubit gate: a matrix is a hash with the row-major interleaved scalars in m.
my $gate = rx(0.5);
print 'rx(0.5) real part of the first entry: ', fmt( $gate->{m}[0] ), "\n";

# 2. Euler angles of that gate.
my $euler = zyz_angles($gate);
print 'zyz_angles of rx(0.5): ', join( q{ }, sort keys %{$euler} ), "\n";

# 3. A two-qubit gate and its Weyl coordinates.
my $canonical = canonical_gate( 0.25, 0.125, 0.0625 );
print 'weyl_coordinates: ', fmt( @{ weyl_coordinates($canonical) } ), "\n";

# 4. The Kronecker product has 32 scalars.
my $product = kron( $gate, ry(0.25) );
print 'kron scalars: ', scalar @{ $product->{m} }, "\n";

# 5. The number of CNOT gates that the gate needs.
my $count = cnot_count( $canonical, 1e-9 );
print 'cnot_count: ', ( ref $count ? join( q{ }, %{$count} ) : $count ), "\n";

# 6. An error is an object; catch it with eval and test it with isa.
my $result = eval { zyz_angles( { m => [ (0) x 8 ] } ) };
if ( !defined $result && ref $@ && $@->isa('Math::RiceMath::Unitary::Error') ) {
    print 'caught ', ref $@, ': ', $@->kind_name, q{ }, $@->field, "\n";
}
else {
    print "no error\n";
}
