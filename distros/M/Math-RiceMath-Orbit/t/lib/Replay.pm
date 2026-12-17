package Replay;
use 5.020;
use strict;
use warnings;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
require Math::RiceMath::Orbit;

# Independent public argument/result shapes, in the native function-number order.
# Each row gives name, argument shapes, result shape and flat integer positions.
my @functions = (
    [ 'true_from_eccentric',             's s',                     's',           [] ],
    [ 'eccentric_from_true',             's s',                     's',           [] ],
    [ 'mean_from_eccentric',             's s',                     's',           [] ],
    [ 'true_from_hyperbolic',            's s',                     's',           [] ],
    [ 'hyperbolic_from_true',            's s',                     's',           [] ],
    [ 'mean_from_hyperbolic',            's s',                     's',           [] ],
    [ 'eccentric_from_mean',             's s',                     's',           [] ],
    [ 'hyperbolic_from_mean',            's s',                     's',           [] ],
    [ 'true_from_parabolic_mean',        's',                       's',           [] ],
    [ 'parabolic_mean_from_true',        's',                       's',           [] ],
    [ 'true_from_mean',                  's s',                     's',           [] ],
    [ 'stumpff_c2',                      's',                       's',           [] ],
    [ 'stumpff_c3',                      's',                       's',           [] ],
    [ 'classical_to_state',              'Classical s',             'State',       [] ],
    [ 'state_to_classical',              'State s',                 'Classical',   [] ],
    [ 'equinoctial_to_state',            'Equinoctial s',           'State',       [] ],
    [ 'state_to_equinoctial',            'State s',                 'Equinoctial', [] ],
    [ 'classical_to_equinoctial',        'Classical',               'Equinoctial', [] ],
    [ 'equinoctial_to_classical',        'Equinoctial',             'Classical',   [] ],
    [ 'propagate',                       'State s s',               'State',       [] ],
    [ 'j2_rates',                        's s s s s s',             'Rates',       [] ],
    [ 'hohmann',                         's s s',                   'Hohmann',     [] ],
    [ 'bielliptic',                      's s s s',                 'Bielliptic',  [] ],
    [ 'plane_change',                    's s',                     's',           [] ],
    [ 'combined_plane_change',           's s s',                   's',           [] ],
    [ 'universal_anomaly',               's s s s s',               's',           [] ],
    [ 'sun_synchronous_inclination',     's s s s s s',             's',           [] ],
    [ 'lambert',                         'Vector Vector s s s',     'Lambert',     [8] ],
    [ 'classical_to_delaunay',           'Classical s',             'Delaunay',    [] ],
    [ 'delaunay_to_classical',           'Delaunay s',              'Classical',   [] ],
    [ 'flight_path_angle',               's s',                     's',           [] ],
    [ 'radius_at_true',                  's s s',                   's',           [] ],
    [ 'speed_at_true',                   's s s s',                 's',           [] ],
    [ 'true_at_radius',                  's s s',                   's',           [] ],
    [ 'mean_longitude_from_true',        's s s',                   's',           [] ],
    [ 'eccentric_longitude_from_mean',   's s s',                   's',           [] ],
    [ 'true_longitude_from_mean',        's s s',                   's',           [] ],
    [ 'nodal_period',                    's s s s s s',             's',           [] ],
    [ 'apsidal_period',                  's s s s s s',             's',           [] ],
    [ 'sun_synchronous_semi_major_axis', 's s s s s s',             's',           [] ],
    [ 'time_of_flight',                  's s s s s',               's',           [] ],
    [ 'true_at_time',                    's s s s s',               's',           [] ],
    [ 'lambert_multi',                   'Vector Vector s s s s s', 'Lambert',     [ 8, 9, 10 ] ],
    [ 'lambert_min_energy',              'Vector Vector s s',       'Pair',        [7] ],
    [ 'lambert_parabolic_time',          'Vector Vector s s',       's',           [7] ],
    [ 'departure_delta_v',               's s s',                   's',           [] ],
    [ 'phasing',                         's s s s',                 'Hohmann',     [2] ],
    [ 'rendezvous_phase_angle',          's s s',                   's',           [] ],
    [ 'propagate_j2_secular',            'Classical s s s s',       'Classical',   [] ],
    [ 'add',                             'Vector Vector',           'Vector',      [] ],
    [ 'sub',                             'Vector Vector',           'Vector',      [] ],
    [ 'scale',                           's Vector',                'Vector',      [] ],
    [ 'dot',                             'Vector Vector',           's',           [] ],
    [ 'cross',                           'Vector Vector',           'Vector',      [] ],
    [ 'norm',                            'Vector',                  's',           [] ],
);
my %table  = map { $_->[0] => $_ } @functions;
my %shapes = (
    Classical   => [qw(p e i raan argp nu)],
    Equinoctial => [qw(p f g h k l)],
    Delaunay    => [qw(big_l big_g big_h l g h)],
    State       => [qw(r v)],
    Lambert     => [qw(v1 v2)],
    Pair        => [qw(axis time)],
    Hohmann     => [qw(dv1 dv2 tof)],
    Bielliptic  => [qw(dv1 dv2 dv3 tof)],
    Rates       => [qw(raan_dot argp_dot mean_anomaly_dot)],
);

sub names {
    return map { $_->[0] } @functions;
}

sub decode {
    my ($text) = @_;
    return ()                      if $text eq '-';
    croak 'Invalid transport bits' if $text eq q{};
    my @parts = split /,/xms, $text, -1;
    croak 'Invalid transport bits' if grep { !/\A[0-9a-f]{16}\z/xms } @parts;
    return map                             { unpack 'd<', scalar reverse pack 'H*', $_ } @parts;
}

sub bits {
    my ( $value, $precision ) = @_;
    return $precision eq 'f32'
        ? sprintf '%08x', unpack 'L<', pack 'f<', $value
        : sprintf '%016x', unpack 'Q<', pack 'd<', $value;
}

sub decode_line {
    my ($line) = @_;
    my @cells  = split /\t/xms, $line, -1;
    croak 'Expected eight R columns' if @cells != 8;
    my ( $tag, $precision, $number, $case, $input, $output, $status, $field ) = @cells;
    croak 'Invalid R header' if $tag ne 'R' || $precision !~ /\Af(?:32|64)\z/xms;
    croak 'Unknown function number'
        if $number !~ /\A[0-9]+\z/xms || $number >= @functions;
    croak 'Invalid status' if $status !~ /\A[0-9]+\z/xms;
    my @inputs  = decode($input);
    my @outputs = decode($output);
    return {
        precision => $precision,
        name      => $functions[$number][0],
        case      => $case,
        inputs    => \@inputs,
        outputs   => $output,
        status    => 0 + $status,
        field     => $field,
    };
}

sub read_replay {
    my $path = $ENV{RICEMATH_ORBIT_RESULTS};
    croak 'RICEMATH_ORBIT_RESULTS must name the native Rust fixture results' if !$path;
## no critic (InputOutput::RequireBriefOpen) -- Parse the reference stream before closing its handle.
    open my $input, '<', $path or croak "Cannot open $path: $!";
    my ( @rows, %cases, $end );
    while ( my $line = <$input> ) {
        chomp $line;
        croak 'END must be last' if defined $end;
        if ( $line =~ /\AEND[ ]([0-9]+)\z/xms ) {
            $end = 0 + $1;
            next;
        }
        my $row = decode_line($line);
        croak 'Duplicate fixture case' if $cases{ $row->{case} }++;
        push @rows, $row;
    }
    close $input or croak "Cannot close $path: $!";
    croak 'One final END <count> is required' if !defined $end;
    return ( \@rows, $end );
}

sub take_argument {
    my ( $shape, $values ) = @_;
    return shift @{$values}            if $shape eq 's';
    return [ splice @{$values}, 0, 3 ] if $shape eq 'Vector';
    my %element;
    for my $field ( @{ $shapes{$shape} } ) {
        $element{$field} = $shape eq 'State' ? [ splice @{$values}, 0, 3 ] : shift @{$values};
    }
    return \%element;
}

sub arguments {
    my ($row) = @_;
    my ( undef, $input_shapes, undef, $integers ) = @{ $table{ $row->{name} } };
    my @values      = @{ $row->{inputs} };
    my @input_types = split /[ ]/xms, $input_shapes;
    my $width       = 0;
    $width += $_ eq 's' ? 1 : $_ eq 'Vector' ? 3 : 6 for @input_types;
    croak 'Wrong flat argument count' if @values != $width;
    for my $position ( @{$integers} ) {
        croak 'Noninteger option' if $values[$position] != int $values[$position];
        $values[$position] = int $values[$position];
    }
    my @args = map { take_argument( $_, \@values ) } @input_types;
    croak 'Wrong flat argument count' if @values;
    return @args;
}

sub flatten {
    my ( $value, $shape ) = @_;
    return ($value)  if $shape eq 's';
    return @{$value} if $shape eq 'Vector';
    return map { ref $_ ? @{$_} : $_ } @{$value}{ @{ $shapes{$shape} } };
}

sub compare_row {
    my ($row) = @_;
    my ( $base, $input_shapes, $output_shape ) = @{ $table{ $row->{name} } };
    my $name     = $base . ( $row->{precision} eq 'f32' ? '_f32' : q{} );
    my $function = Math::RiceMath::Orbit->can($name) or croak "No public sub $name";
    my ( $status, $field, $output ) = ( 0, '-', '-' );
    my @args = arguments($row);
    my $ok   = eval {
        my $result = $function->(@args);
        $output = join q{,}, map { bits( $_, 'f64' ) } flatten( $result, $output_shape );
        1;
    };
    if ( !$ok ) {
        my $error = $@;
        croak $error if !blessed($error) || !$error->isa('Math::RiceMath::Orbit::Error');
        $status = $error->status;
        $field  = $error->field || '-';
    }

    # Native record-field faults lack a position; the C API assigns argument zero.
    my $expected_status = $row->{status};
    $expected_status += 256
        if $expected_status == 1
        && $input_shapes =~ /\A(?:Classical|State|Equinoctial|Delaunay)/xms;
    my $actual   = join "\t", $status, $field, $output;
    my $expected = join "\t", $expected_status, $row->{field}, $row->{outputs};
    return if $actual eq $expected;
    return "$row->{case} $row->{precision} $name: expected $expected; got $actual";
}

sub fresh_component {
    my ( $result, $field ) = @_;
    return $result if $field eq '-';
    if ( $field =~ /\A(.+)_([xyz])\z/xms ) {
        my ( $name, $axis ) = ( $1, $2 );
        return $result->{$name}[ index 'xyz', $axis ];
    }
    return $result->{$field};
}

sub fresh_row {
    my ( $row, $precision ) = @_;
    my @values = map { 0 + $row->{$_} } grep { $row->{$_} ne '-' } map {"a$_"} 1 .. 10;
    if ( $row->{function} =~ /\Alambert/xms ) {
        my ( $direction, $revs, $branch ) = split /:/xms, ( split m{/}xms, $row->{variant} )[0];
        push @values, $direction eq 'retrograde' ? 1 : 0;
        push @values, $revs, $branch eq 'right' ? 1 : 0 if $row->{function} eq 'lambert_multi';
    }
    my @rounded = map { $precision eq '32' ? unpack( 'f', pack 'f', $_ ) : $_ } @values;
    my $name    = $row->{function} . ( $precision eq '32' ? '_f32' : q{} );
    my $result  = Math::RiceMath::Orbit->can($name)
        ->( arguments( { name => $row->{function}, inputs => \@rounded } ) );
    my $field = ( split m{/}xms, $row->{variant} )[-1];
    my %pair  = ( semi_major_axis => 'axis', tof => 'time' );
    $field = $pair{$field} if $row->{function} eq 'lambert_min_energy';
    my $bound = $row->{k} * 2**( $precision eq '32' ? -23 : -52 ) * $row->{"scale$precision"};
    return abs( fresh_component( $result, $field ) - $row->{"o$precision"} ) <= $bound;
}

sub fresh_points {
    my ($path) = @_;
    open my $input, '<', $path or croak "Cannot open fresh O: $!";
    my @lines = grep { !/\A[#]/xms } <$input>;
    close $input or croak "Cannot close fresh O: $!";
    chomp @lines;
    my @columns = split /\t/xms, shift @lines;
    my ( $count, $failed ) = ( 0, 0 );
    for my $line (@lines) {
        my %row;
        @row{@columns} = split /\t/xms, $line;
        for my $precision (qw(64 32)) {
            $failed++ if !fresh_row( \%row, $precision );
            $count++;
        }
    }
    return ( $count, $failed, 2 * scalar @lines );
}

1;
__END__

=head1 NAME

Replay - Native Rust fixture transport and public Perl replay helpers

=cut
