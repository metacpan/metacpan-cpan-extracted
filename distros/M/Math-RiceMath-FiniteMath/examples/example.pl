package main;

use strict;
use warnings;
use Math::RiceMath::FiniteMath qw(pmt annuity_pv total_interest effective_rate straight_line);

my $end = Math::RiceMath::FiniteMath::When->end;

my $payment = pmt( 0.05 / 12, 360, 200_000, 0, $end );
printf "payment: %.2f\n",        $payment;
printf "annuity_pv: %.2f\n",     annuity_pv( 0.01, 12, 100, $end );
printf "total_interest: %.2f\n", total_interest( 0.01, 12, 1000 );
printf "effective_rate: %.6f\n", effective_rate( 0.12, 12 );
printf "straight_line: %.2f\n",  straight_line( 10_000, 1_000, 9 );

my $ok = eval { pmt( 0.01, 0, 1000, 0, $end ); 1 };
if ( !$ok ) {
    my $err = $@;
    if ( ref $err && $err->isa('Math::RiceMath::FiniteMath::Error') ) {
        print 'error kind: ', $err->kind,    "\n";
        print 'error: ',      $err->message, "\n";
    }
}

1;
