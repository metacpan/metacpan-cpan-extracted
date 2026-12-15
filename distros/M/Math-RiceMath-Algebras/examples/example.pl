package main;

use 5.020;
use strict;
use warnings;

use Carp qw(croak);

use Math::RiceMath::Algebras qw(Signature mul inverse dual_sin split_polar is_commutative);

my $quaternion = Signature()->QUATERNION;
my @i          = ( 0, 1, 0, 0 );
my @j          = ( 0, 0, 1, 0 );
my @product    = (0) x 4;
mul( $quaternion, \@i, \@j, \@product );
say 'i * j = [', join( q{, }, @product ), ']';

my @inverse = (0) x 4;
inverse( $quaternion, [ 2, 0, 0, 0 ], \@inverse );
say 'inverse of 2 = [', join( q{, }, @inverse ), ']';

my $dual = dual_sin( [ 0, 1 ] );
say 'dual sin(0 + e) = [', join( q{, }, @{$dual} ), ']';

my $polar = split_polar( [ 5, 3 ] );
say 'split polar = [', join( q{, }, map { sprintf '%.6f', $_ } @{$polar} ), ']';

say 'quaternions commutative: ', is_commutative($quaternion) ? 'yes' : 'no';

my @none = (0) x 4;
my $ok   = eval { inverse( $quaternion, [ 0, 0, 0, 0 ], \@none ); 1 };
if ( !$ok ) {
    my $error = $@;
    if ( ref $error && $error->isa('Math::RiceMath::Algebras::Error::NoValue') ) {
        say 'caught ', $error->kind, ': ', $error->message;
    }
    else {
        croak "Unexpected error: $error";
    }
}
else {
    croak 'Expected the zero inverse to fail';
}

1;
