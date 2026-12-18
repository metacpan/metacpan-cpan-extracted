#!/usr/bin/perl
# Water droplet: lengths are in micrometres, like the C and Python examples.
use strict;
use warnings;
use Math::RiceMath::Mie qw(
    size_parameter relative_index work_len q_ext q_sca q_abs
    asymmetry cross_section phase_function amplitude_s1 q_ext_f32
);

my ( $radius, $wavelength, $n_medium ) = ( 0.5, 0.55, 1.0 );
my $x = size_parameter( $radius, $wavelength, $n_medium );
printf "size_parameter = %.15g\n", $x;
my $m = relative_index( 1.33, $n_medium );
printf "relative_index = %.15g %.15g\n", $m->{re}, $m->{im};
printf "work_len = %d\n", work_len($x);
my $ext = q_ext( $x, $m );
printf "q_ext = %.15g\n",         $ext;
printf "q_sca = %.15g\n",         q_sca( $x, $m );
printf "q_abs = %.15g\n",         q_abs( $x, $m );
printf "asymmetry = %.15g\n",     asymmetry( $x, $m );
printf "cross_section = %.15g\n", cross_section( $ext, $radius );

for my $mu ( -1, 0, 1 ) {
    printf "phase_function(%d) = %.15g\n", $mu, phase_function( $x, $m, $mu );
}
my $s1 = amplitude_s1( $x, $m, 1.0 );
printf "amplitude_s1(1) = %.15g %.15g\n", $s1->{re}, $s1->{im};
printf "q_ext_f32 = %.6g\n", q_ext_f32( $x, $m );

my $ok    = eval { q_ext( 2e4, $m ); 1 };
my $error = $@;
if ( !$ok && ref $error && $error->isa('Math::RiceMath::Mie::Error::InvalidInput') ) {
    printf "q_ext(2e4) = %d %d %s %s\n", $error->status, $error->kind, $error->kind_name,
        $error->field;
}
else {
    print "q_ext(2e4) did not fail as expected\n";
}
