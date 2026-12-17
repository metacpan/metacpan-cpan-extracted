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

# Given native Rust reference results, when each wrapper runs, then its bits match.
# Reference values come from one Rust fixture_results run, plus the vector probe below.
my @names
    = qw(true_from_eccentric eccentric_from_true mean_from_eccentric true_from_hyperbolic hyperbolic_from_true mean_from_hyperbolic eccentric_from_mean hyperbolic_from_mean true_from_parabolic_mean parabolic_mean_from_true true_from_mean stumpff_c2 stumpff_c3 classical_to_state state_to_classical equinoctial_to_state state_to_equinoctial classical_to_equinoctial equinoctial_to_classical propagate j2_rates hohmann bielliptic plane_change combined_plane_change universal_anomaly sun_synchronous_inclination lambert classical_to_delaunay delaunay_to_classical flight_path_angle radius_at_true speed_at_true true_at_radius mean_longitude_from_true eccentric_longitude_from_mean true_longitude_from_mean nodal_period apsidal_period sun_synchronous_semi_major_axis time_of_flight true_at_time lambert_multi lambert_min_energy lambert_parabolic_time departure_delta_v phasing rendezvous_phase_angle propagate_j2_secular add sub scale dot cross norm);
my @part3
    = qw(classical_to_state state_to_classical equinoctial_to_state state_to_equinoctial classical_to_equinoctial equinoctial_to_classical propagate universal_anomaly lambert classical_to_delaunay delaunay_to_classical flight_path_angle radius_at_true speed_at_true true_at_radius mean_longitude_from_true eccentric_longitude_from_mean true_longitude_from_mean lambert_multi lambert_min_energy lambert_parabolic_time propagate_j2_secular add sub scale dot cross norm);
my %wanted = map { ( $_ => 1, "${_}_f32" => 1 ) } @part3;
my %shapes = (
    Classical   => [qw(p e i raan argp nu)],
    Equinoctial => [qw(p f g h k l)],
    Delaunay    => [qw(big_l big_g big_h l g h)],
    State       => [qw(r v)],
    Lambert     => [qw(v1 v2)],
    Pair        => [qw(axis time)],
    Vector      => [],
);
my ( %in, %out );
for my $group (
    [   Classical =>
            qw(classical_to_state classical_to_delaunay classical_to_equinoctial propagate_j2_secular)
    ],
    [ Equinoctial => qw(equinoctial_to_state equinoctial_to_classical) ],
    [ State       => qw(state_to_classical state_to_equinoctial propagate) ],
    [ Delaunay    => qw(delaunay_to_classical) ],
    )
{
    my ( $shape, @functions ) = @{$group};
    @in{@functions} = ($shape) x @functions;
}
for my $group (
    [ State => qw(classical_to_state equinoctial_to_state propagate) ],
    [   Classical =>
            qw(state_to_classical equinoctial_to_classical delaunay_to_classical propagate_j2_secular)
    ],
    [ Equinoctial => qw(classical_to_equinoctial state_to_equinoctial) ],
    [ Delaunay    => qw(classical_to_delaunay) ],
    [ Lambert     => qw(lambert lambert_multi) ],
    [ Pair        => qw(lambert_min_energy) ],
    )
{
    my ( $shape, @functions ) = @{$group};
    @out{@functions} = ($shape) x @functions;
}

sub input_record {
    my ( $shape, $values ) = @_;
    my @fields = @{ $shapes{$shape} };
    return { map { $_ => ( $shape eq 'State' ? [ splice @{$values}, 0, 3 ] : shift @{$values} ) }
            @fields };
}
my ( %count, %seen );

sub replay_orbits {
    my $path = $ENV{RICEMATH_ORBIT_RESULTS} // 'target/perl/fixture_results.tsv';
## no critic (InputOutput::RequireBriefOpen) -- Stream Rust reference rows without retaining the table.
    open my $refs, '<', $path or croak "Cannot open $path: $!";
    while ( my $line = <$refs> ) {
        my ( $tag, $type, $number, $case, $input, $output, $status ) = split /\t/xms, $line;
        next if $tag ne 'R' || $status || $number >= 49;
        my $base = $names[$number];
        my $name = $base . ( $type eq 'f32' ? '_f32' : q{} );
        next if !$wanted{$name} || ( $count{$name} // 0 ) >= 2 || $seen{"$name:$input"}++;
        my @args = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $input;
        unshift @args, input_record( $in{$base}, \@args ) if $in{$base};
        if ( $base =~ /\Alambert/xms ) {
            @args = ( [ splice @args, 0, 3 ], [ splice @args, 0, 3 ], @args );
        }
        my $got = Math::RiceMath::Orbit->can($name)->(@args);
        my @got
            = $out{$base}
            ? map { ref $_ ? @{$_} : $_ } @{$got}{ @{ $shapes{ $out{$base} } } }
            : ($got);
        my @want   = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $output;
        my $format = $type eq 'f32' ? 'f' : 'd';
        is( [ map { unpack 'H*', pack $format, $_ } @got ],
            [ map { unpack 'H*', pack $format, $_ } @want ],
            "$name Rust bits $case"
        );
        $count{$name}++;
    }
    close $refs or croak "Cannot close $path: $!";
    return;
}

sub replay_vectors {

    # Generated from one direct Rust vector run (f64 and f32); compare via pack f for f32.
    my @lines = split /[;\n]/xms, <<'RUST_BITS';
add d> 1.25,2.5,-3,-0.5,4,1 3fe8000000000000,401a000000000000,c000000000000000;sub d> 1.25,2.5,-3,-0.5,4,1 3ffc000000000000,bff8000000000000,c010000000000000
scale d> 0.75,1.25,2.5,-3 3fee000000000000,3ffe000000000000,c002000000000000;dot d> 1.25,2.5,-3,-0.5,4,1 4019800000000000
cross d> 1.25,2.5,-3,-0.5,4,1 402d000000000000,3fd0000000000000,4019000000000000;norm d> 1.25,2.5,-3 401066b651a8ab0f
add d> 0.125,-4,2,3,0.5,-1 4009000000000000,c00c000000000000,3ff0000000000000;sub d> 0.125,-4,2,3,0.5,-1 c007000000000000,c012000000000000,4008000000000000
scale d> -2,0.125,-4,2 bfd0000000000000,4020000000000000,c010000000000000;dot d> 0.125,-4,2,3,0.5,-1 c00d000000000000
cross d> 0.125,-4,2,3,0.5,-1 4008000000000000,4018800000000000,4028200000000000;norm d> 0.125,-4,2 4011e5417710e2b8
add f> 1.25,2.5,-3,-0.5,4,1 3f400000,40d00000,c0000000;sub f> 1.25,2.5,-3,-0.5,4,1 3fe00000,bfc00000,c0800000
scale f> 0.75,1.25,2.5,-3 3f700000,3ff00000,c0100000;dot f> 1.25,2.5,-3,-0.5,4,1 40cc0000
cross f> 1.25,2.5,-3,-0.5,4,1 41680000,3e800000,40c80000;norm f> 1.25,2.5,-3 408335b2
add f> 0.125,-4,2,3,0.5,-1 40480000,c0600000,3f800000;sub f> 0.125,-4,2,3,0.5,-1 c0380000,c0900000,40400000
scale f> -2,0.125,-4,2 be800000,41000000,c0800000;dot f> 0.125,-4,2,3,0.5,-1 c0680000
cross f> 0.125,-4,2,3,0.5,-1 40400000,40c40000,41410000;norm f> 0.125,-4,2 408f2a0c
RUST_BITS
    for my $line (@lines) {
        chomp $line;
        my ( $base, $format, $input, $output ) = split /[ ]/xms, $line;
        my @args = split /,/xms, $input;
        my $s    = $base eq 'scale' ? shift @args : undef;
        @args = ( [ splice @args, 0, 3 ], @args ? [@args] : () );
        unshift @args, $s if defined $s;
        my $name = $base . ( $format eq 'f>' ? '_f32' : q{} );
        my $got  = Math::RiceMath::Orbit->can($name)->(@args);
        my @got  = ref $got ? @{$got} : ($got);
        is( [ map { unpack 'H*',    pack $format,             $_ } @got ],
            [ map { sprintf '%0*s', $format eq 'f>' ? 8 : 16, $_ } split /,/xms, $output ],
            "$name direct Rust bits"
        );
        $count{$name}++;
    }
    return;
}

sub check_errors {

    # Given invalid C inputs, when called, then the exception preserves every detail field.
    for my $case (
        [ 'norm', [undef], 260, 'a', 'the pointer is null' ],
        [   'radius_at_true', [ -1, 0.1, 0 ],
            257, 'p', 'must be finite and greater than 0',

        ],
        [ 'mean_longitude_from_true', [ 'NaN', 0, 0 ], 257, 'f', 'must be finite', ],
        [   'lambert', [ [ 1, 0, 0 ], [ 0, 1, 0 ], 1, 1, 2 ],
            1281, 'direction', 'must be 0 (prograde) or 1 (retrograde)',

        ],
        [   'universal_anomaly', [ -1, 0, 1, 1, 1 ],
            257, 'r0', 'must be finite and greater than 0',

        ],
        )
    {
        my ( $base, $args, $status, $field, $reason ) = @{$case};
        my $class = ( $status & 255 ) == 4 ? 'NullPointer'  : 'InvalidInput';
        my $kind  = ( $status & 255 ) == 4 ? 'null_pointer' : 'invalid_input';
        for my $suffix ( q{}, '_f32' ) {
            my $e = dies( sub { Math::RiceMath::Orbit->can( $base . $suffix )->( @{$args} ) } );
            isa_ok( $e, [ 'Math::RiceMath::Orbit::Error::' . $class ] );
            is( [ $e->status, $e->kind,      $e->kind_name, $e->field, $e->reason, $e->position ],
                [ $status,    $status & 255, $kind, $field, $reason, int( $status / 256 ) - 1 ],
                'C error details'
            );
            is( [ $e->expected, $e->found, $e->index, $e->expected_value, $e->found_value ],
                [ (undef) x 5 ],
                'unset numeric details'
            );
        }
    }
    return;
}
replay_orbits();
replay_vectors();
for my $name ( sort keys %wanted ) {
    is( $count{$name}, 2, "$name has two distinct valid inputs" );
}
check_errors();
my $module = $INC{'Math/RiceMath/Orbit.pm'};
open my $pod, '<', $module or croak "Cannot open $module: $!";
my $text = do { local $/ = undef; <$pod> };
close $pod or croak "Cannot close $module: $!";

for my $name (@Math::RiceMath::Orbit::EXPORT_OK) {
    like( $text, qr/^=head2[ ]\Q$name\E\s*$/xms, "$name has POD" );
}
done_testing();
1;
