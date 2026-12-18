package main;
use strict;
use warnings;
use Carp                qw(croak);
use Math::RiceMath::Ode qw(solve solve_dense solve_event work_len lu_factor lu_solve);

my $decay   = sub { my ( $t, $y ) = @_; return [ -$y->[0] ] };
my $options = { rtol => 1e-8, atol => 1e-10 };
my $work    = [ (0) x work_len( 7, 1 ) ];
my $y       = [1];
my $stats   = solve( 'dopri5', $decay, 0, 1, $y, $options, $work );
printf "solve: y=%.6f accepted=%d\n", $y->[0], $stats->{accepted};

my $samples = [ 0, 0 ];
solve_dense( 'dopri5', $decay, 0, [1], [ 0.5, 1 ], $samples, $options, $work );
printf "dense: %.6f %.6f\n", @{$samples};

my $g     = sub { my ( $t, $state ) = @_; return $state->[0] - 0.5 };
my $event = solve_event( 'dopri5', $decay, $g, 0, 2, [1], $options, [ @{$work}, 0 ] );
printf "event: found=%d t=%.6f\n", $event->{found}, $event->{t};

my ( $a, $pivots, $b ) = ( [ 2, 1, 1, 3 ], [ 0, 0 ], [ 1, 2 ] );
lu_factor( $a, 2, $pivots );
lu_solve( $a, 2, $pivots, $b );
printf "linear: %.6f %.6f\n", @{$b};

my $ok    = eval { solve( 'rk4', $decay, 0, 1, [1], $options, $work ); 1 };
my $error = $@;
croak 'Expected an InvalidInput error'
    if $ok || !ref $error || !$error->isa('Math::RiceMath::Ode::Error::InvalidInput');
printf "error: %s field=%s reason=%s\n", $error->kind_name, $error->field, $error->reason;

1;
