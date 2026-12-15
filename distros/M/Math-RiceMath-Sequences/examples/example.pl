#!/usr/bin/env perl

package main;

use strict;
use warnings;
use Carp qw(croak);
use Math::RiceMath::Sequences
    qw(fibonacci binomial totient primes_into binomial_transform prev_prime);

print 'F(20) = ',       fibonacci(20),     "\n" or croak "print: $!";
print 'C(10, 3) = ',    binomial( 10, 3 ), "\n" or croak "print: $!";
print 'totient(12) = ', totient(12),       "\n" or croak "print: $!";
my @primes = (0) x 5;
primes_into( \@primes );
print 'primes = ', join( ', ', @primes ), "\n" or croak "print: $!";
my @transformed = (0) x 4;
binomial_transform( [ 1, 1, 1, 1 ], \@transformed );
print 'binomial transform = ', join( ', ', @transformed ), "\n" or croak "print: $!";

my $success = eval { prev_prime(2); 1 };
my $error   = $@;
if ( !$success && ref $error && $error->isa('Math::RiceMath::Sequences::Error::NoValue') ) {
    print 'prev_prime(2): ', $error->kind, "\n" or croak "print: $!";
}
else { croak 'expected NoValue from prev_prime(2)' }

1;
