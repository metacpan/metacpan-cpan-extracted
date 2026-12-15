package main;

use strict;
use warnings;
use Carp qw(croak);

use Math::RiceMath::FiniteFieldsCodes qw(is_prime mul hamming_encode singleton_bound);

print 'prime: ', is_prime(17), "\n";
my $field   = Math::RiceMath::FiniteFieldsCodes::Fp->new(5);
my @product = (0) x 3;
mul( $field, [ 1, 1 ], [ 2, 1 ], \@product );
print 'product: ',         join( q{,}, @product ),     "\n";
print 'Hamming word: ',    hamming_encode( 3, 5 ),     "\n";
print 'Singleton bound: ', singleton_bound( 2, 7, 3 ), "\n";
my $success = eval { Math::RiceMath::FiniteFieldsCodes::Fp->new(4); 1 };

if ( !$success ) {
    my $error = $@;
    croak $error
        if !ref $error || !$error->isa('Math::RiceMath::FiniteFieldsCodes::Error::InvalidInput');
    print 'caught: ', $error->kind, ' (', $error->name, ")\n";
}

1;
