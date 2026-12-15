package main;

use 5.020;
use strict;
use warnings;

use Math::RiceMath::EllipticModular qw(ellipk jacobi_sn_cn_dn nome klein_j reduce_tau);

my $complex = Math::RiceMath::EllipticModular->Complex;
my $error   = Math::RiceMath::EllipticModular->Error;

printf "ellipk(0.5) = %.12f\n", ellipk(0.5);

my ( $sn, $cn, $dn ) = jacobi_sn_cn_dn( 0.5, 0.5 );
printf "sn, cn, dn = %.9f %.9f %.9f\n", $sn, $cn, $dn;

printf "nome(0.5) = %.12f\n", nome(0.5);

my $j = klein_j( $complex->new( 0, 1 ) );
printf "klein_j(i) = %.6f %+.6fi\n", $j->re, $j->im;

my $reduced = reduce_tau( $complex->new( 2.25, 1 ) );
printf "reduce_tau(2.25 + i) is a %s\n", ref $reduced;

my $ok = eval { ellipk(2); 1 };
if ( !$ok && ref $@ && $@->isa($error) ) {
    printf "error kind %s: %s\n", $@->kind, $@->message;
}

1;
