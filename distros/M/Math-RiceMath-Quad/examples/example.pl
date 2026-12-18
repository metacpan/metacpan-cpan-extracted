package main;
use strict;
use warnings;
use Carp                 qw(croak);
use POSIX                qw(HUGE_VAL);
use Math::RiceMath::Quad qw(qags gauss_legendre adaptive_simpson exp_sinh simpson_f32);

my $square = sub { my ($x) = @_; return $x * $x; };
my $qags   = qags( $square, 0, 1, undef, 50 );
croak 'qags did not converge' if $qags->{status};
printf "qags: %.12g\n",           $qags->{value};
printf "gauss_legendre: %.12g\n", gauss_legendre( $square, 0, 1, 8 );
my $adaptive = adaptive_simpson( $square, 0, 1, undef );
croak 'adaptive_simpson did not converge' if $adaptive->{status};
printf "adaptive_simpson: %.12g\n", $adaptive->{value};
my $infinite = exp_sinh( sub { my ($x) = @_; return 1 / ( 1 + $x * $x ); }, 0, HUGE_VAL, undef );
croak 'exp_sinh did not converge' if $infinite->{status};
printf "exp_sinh: %.12g\n",   $infinite->{value};
printf "simpson_f32: %.6g\n", simpson_f32( [ 0, 1, 4 ], 0.5 );

my $ok = eval { qags( $square, 0, 1, undef, 51 ); 1 };
if ( !$ok ) {
    my $error = $@;
    croak $error if !ref $error || !$error->isa('Math::RiceMath::Quad::Error::InvalidInput');
    printf "error: %s field=%s position=%d\n", $error->kind_name, $error->field, $error->position;
}
croak 'expected an invalid workspace error' if $ok;

1;
