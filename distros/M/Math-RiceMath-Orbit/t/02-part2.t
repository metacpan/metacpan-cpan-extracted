package main;
use 5.020;
use strict;
use warnings;
use FindBin qw($Bin);
use Carp    qw(croak);
require Test2::V0;
Test2::V0->import();
plan( skip_all => 'repository checkout required' )
    if !-e "$Bin/../../.git" && !$ENV{RICEMATH_ORBIT_RESULTS};
require Math::RiceMath::Orbit;

# References come from one native Rust fixture_results run made by the gate.
my @names
    = qw(true_from_eccentric eccentric_from_true mean_from_eccentric true_from_hyperbolic hyperbolic_from_true mean_from_hyperbolic eccentric_from_mean hyperbolic_from_mean true_from_parabolic_mean parabolic_mean_from_true true_from_mean stumpff_c2 stumpff_c3 classical_to_state state_to_classical equinoctial_to_state state_to_equinoctial classical_to_equinoctial equinoctial_to_classical propagate j2_rates hohmann bielliptic plane_change combined_plane_change universal_anomaly sun_synchronous_inclination lambert classical_to_delaunay delaunay_to_classical flight_path_angle radius_at_true speed_at_true true_at_radius mean_longitude_from_true eccentric_longitude_from_mean true_longitude_from_mean nodal_period apsidal_period sun_synchronous_semi_major_axis time_of_flight true_at_time lambert_multi lambert_min_energy lambert_parabolic_time departure_delta_v phasing rendezvous_phase_angle propagate_j2_secular add sub scale dot cross norm);
my %wanted = map { ( $_ => 1, "${_}_f32" => 1 ) }
    qw(true_from_eccentric eccentric_from_true mean_from_eccentric true_from_hyperbolic hyperbolic_from_true mean_from_hyperbolic eccentric_from_mean hyperbolic_from_mean true_from_parabolic_mean parabolic_mean_from_true true_from_mean stumpff_c2 stumpff_c3 j2_rates hohmann bielliptic plane_change combined_plane_change sun_synchronous_inclination nodal_period apsidal_period sun_synchronous_semi_major_axis time_of_flight true_at_time departure_delta_v phasing rendezvous_phase_angle);
my %seen;
my %count;
my %fields = (
    hohmann    => [qw(dv1 dv2 tof)],
    bielliptic => [qw(dv1 dv2 dv3 tof)],
    phasing    => [qw(dv1 dv2 tof)],
    j2_rates   => [qw(raan_dot argp_dot mean_anomaly_dot)]
);
my $path = $ENV{RICEMATH_ORBIT_RESULTS} // 'target/perl/fixture_results.tsv';
## no critic (InputOutput::RequireBriefOpen) -- Stream reference rows to keep memory bounded.
open my $refs, '<', $path or croak "Cannot open $path: $!";

while ( my $line = <$refs> ) {
    chomp $line;
    my ( $tag, $type, $number, $case, $input, $output, $status ) = split /\t/xms, $line;
    next if $tag ne 'R' || $status;
    my $base = $names[$number] // q{};
    my $name = $base . ( $type eq 'f32' ? '_f32' : q{} );
    next if !$wanted{$name} || ( $count{$name} // 0 ) >= 2 || $seen{"$name:$input"}++;
    my @args   = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $input;
    my @want   = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $output;
    my $got    = Math::RiceMath::Orbit->can($name)->(@args);
    my @got    = exists $fields{$base} ? @{$got}{ @{ $fields{$base} } } : ($got);
    my $format = $type eq 'f32'        ? 'f'                            : 'd';
    is( [ map { unpack 'H*', pack $format, $_ } @got ],
        [ map { unpack 'H*', pack $format, $_ } @want ],
        "$name Rust bits $case"
    );
    $count{$name}++;
}
close $refs or croak "Cannot close $path: $!";
for my $name ( sort keys %wanted ) {
    is( $count{$name}, 2, "$name has two distinct valid inputs" );
}
for my $case (
    [ 'true_from_eccentric', [ 0.5, 1 ],                    513, 'e' ],
    [ 'j2_rates',            [ -1, 0.1, 0.5, 1, 0.001, 1 ], 257, 'a' ],
    [ 'eccentric_from_mean', [ 0.5, 1 ],                    513, 'e' ],
    [ 'hohmann',             [ -1, 2, 1 ],                  257, 'r1' ],
    [ 'stumpff_c2',          ['NaN'],                       257, 'psi' ]
    )
{
    my ( $base, $args, $status, $field ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $error = dies( sub { Math::RiceMath::Orbit->can( $base . $suffix )->( @{$args} ) } );
        isa_ok( $error, ['Math::RiceMath::Orbit::Error::InvalidInput'] );
        is( $error->status,    $status,                  'C status' );
        is( $error->kind,      1,                        'C kind' );
        is( $error->kind_name, 'invalid_input',          'C kind name' );
        is( $error->field,     $field,                   'C field' );
        is( $error->position,  int( $status / 256 ) - 1, 'C position' );
        ok( length $error->reason, 'C reason' );
        is( $error->found, undef, 'unset numeric detail is absent' );
        like( "$error", qr/\Q$field\E/xms, 'string message includes field' );
    }
}
my $module = $INC{'Math/RiceMath/Orbit.pm'};
open my $pod, '<', $module or croak "Cannot open $module: $!";
my $text = do { local $/ = undef; <$pod> };
close $pod or croak "Cannot close $module: $!";
for my $name ( sort keys %wanted ) {
    like( $text, qr/^=head2[ ]\Q$name\E\s*$/xms, "$name has POD" );
}
my $missing
    = q{eval { require Math::RiceMath::Orbit; Math::RiceMath::Orbit::stumpff_c2(0) };}
    . q{my $e = $@; exit(ref($e) eq 'Math::RiceMath::Orbit::Error::LibraryNotFound'}
    . q{ && "$e" =~ /RICEMATH_ORBIT_LIB/ && "$e" =~ /target.*release/ ? 0 : 1);};
{
    local $ENV{RICEMATH_ORBIT_LIB} = '/nonexistent/ricemath-orbit-test-library';
    is( system( $^X, '-Iperl/lib', '-e', $missing ),
        0, 'missing override names both lookup places' );
}
done_testing();
1;
