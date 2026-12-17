package Replay;
use 5.020;
use strict;
use warnings;
use Carp    qw(croak);
use English qw(-no_match_vars);
use Math::RiceMath::Paraxial;

my %fields = (
    m => [qw(a b c d)],
    r => [qw(height slope)],
    z => [qw(re im)],
    w => [qw(radius position)],
    i => [qw(distance magnification)],
    c => [
        qw(power front_focal_point back_focal_point front_principal_point
            back_principal_point front_nodal_point back_nodal_point)
    ],
    s => [qw(spherical coma astigmatism petzval distortion)],
);

# Transport order is independent of the binding's implementation table.
# u and j mark unsigned and signed integer arguments; all others are floats or records.
my @table = map { [ split /\s+/xms ] } split /\n/xms, <<'TABLE';
propagation f m
thin_lens f m
curved_mirror f m
curved_interface fff m
compose mm m
trace_ray mr r
determinant m f
rayleigh_range fff f
beam_radius fff f
wavefront_curvature ff f
gouy_phase ff f
divergence_half_angle fff f
waist_from_beam ffff w
transform_q mz z
waist_after_system mwfff w
g_parameter ff f
cavity_waist ffff w
gouy_phase_one_pass fff f
thick_lens_matrix fffff m
thick_lens_focal_length fffff f
thin_lens_image ff i
cardinal_points mff c
surface_seidel fffrr s
mirror_spot_radii ffff pair
system_matrix list m
mode_overlap zz f
mode_matching_distances fffff pair
system_image mf i
matrix_from_cardinal fffff m
round_trip_stability m f
round_trip_q m z
round_trip_gouy m f
rayleigh_range_m2 ffff f
divergence_half_angle_m2 ffff f
gouy_phase_hermite_gauss ffuu f
gouy_phase_laguerre_gauss ffuj f
abbe_number fff f
partial_dispersion ffff f
axial_colour ff f
achromat_powers fff pair
secondary_spectrum fffff f
grin_medium ff m
matrix_power mu m
real_refract fffr r
real_transfer fr r
system_seidel special s
stop_shift_seidel sf s
thin_lens_seidel ffffff s
best_form_shape ff f
TABLE
my %missing = map { $_ => 1 } qw(achromat_powers divergence_half_angle_m2
    gouy_phase_hermite_gauss gouy_phase_laguerre_gauss matrix_power rayleigh_range_m2
    system_seidel);

sub decode {
    my ($hex) = @_;
    croak "Invalid transport bits: $hex" if $hex !~ /\A[0-9a-f]{16}\z/xms;
    return unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H*', $hex;
}

sub bits {
    my ( $value, $precision ) = @_;
    return sprintf '%08x',  unpack 'L<', pack 'f<', $value if $precision eq 'f32';
    return sprintf '%016x', unpack 'Q<', pack 'd<', $value;
}

sub decode_values {
    my ($text) = @_;
    return () if $text eq '-';
    return map { decode($_) } split /;/xms, $text;
}

sub arguments {
    my ( $schema, $input ) = @_;
    my @values = decode_values($input);
    my @args;
    if ( $schema eq 'list' ) {
        croak 'Incomplete matrix list' if @values % 4;
        my @matrices;
        while (@values) {
            push @matrices, { map { $_ => shift @values } @{ $fields{m} } };
        }
        return ( \@matrices );
    }
    for my $kind ( split //xms, $schema ) {
        if ( exists $fields{$kind} ) {
            croak 'Incomplete record' if @values < @{ $fields{$kind} };
            push @args, { map { $_ => shift @values } @{ $fields{$kind} } };
        }
        else {
            croak 'Missing scalar' if !@values;
            my $value = shift @values;
            $value = int $value if $kind eq 'u' || $kind eq 'j';
            push @args, $value;
        }
    }
    croak 'Extra arguments' if @values;
    return @args;
}

sub invoke {
    my ( $row,  $precision, $input )  = @_;
    my ( $name, $schema,    $output ) = @{$row};
    my $call = Math::RiceMath::Paraxial->can( $name . ( $precision eq 'f32' ? '_f32' : q{} ) )
        or croak "Missing public function: $name";
    my $result = eval { $call->( arguments( $schema, $input ) ) };
    my $error  = $EVAL_ERROR;
    if ($error) {
        croak "Unexpected exception: $error"
            if !ref $error || !$error->isa('Math::RiceMath::Paraxial::Error');
        return ( $error->status, $error->field || '-', '-' );
    }
    my @out
        = $output eq 'pair'       ? @{$result}
        : exists $fields{$output} ? @{$result}{ @{ $fields{$output} } }
        :                           ($result);
    return ( 0, '-', join ';', map { bits( $_, $precision ) } @out );
}

sub check_row {
    my ( $state, $line ) = @_;
    my @cells = split /\t/xms, $line, -1;
    croak 'R column count' if @cells != 8;
    my ( $tag, $precision, $id, $label, $input, $output, $status, $field ) = @cells;
    croak 'Invalid R header'
        if $tag ne 'R'
        || $precision !~ /\Af(?:32|64)\z/xms
        || $id        !~ /\A(?:0|[1-9][0-9]*)\z/xms
        || $id >= @table
        || $status !~ /\A(?:0|[1-9][0-9]*)\z/xms;
    my $row  = $table[$id];
    my $name = $row->[0];
    $state->{seen}{"$precision:$name"}++;
    $state->{count}++;

    if ( $missing{$name} ) {
        $state->{skipped}{$name}++;
        $state->{skip_count}++;
        return;
    }
    $state->{replayed}++;
    my @actual = invoke( $row, $precision, $input );
    my $expected_bits
        = $output eq '-'
        ? '-'
        : join ';', map { bits( $_, $precision ) } decode_values($output);
    return if join( "\t", @actual ) eq join "\t", $status, $field, $expected_bits;
    $state->{status_differences}++ if $actual[0] != $status;
    $state->{field_differences}++  if $actual[1] ne $field;
    $state->{bit_differences}++    if $actual[2] ne $expected_bits;
    $state->{differences}++;
    push @{ $state->{messages} },
        "$precision $name $label: got @actual; expected $status $field $expected_bits"
        if @{ $state->{messages} } < 10;
    return;
}

sub run {
    my ($path) = @_;
    my $state = {
        count              => 0,
        replayed           => 0,
        skip_count         => 0,
        differences        => 0,
        status_differences => 0,
        field_differences  => 0,
        bit_differences    => 0,
        messages           => [],
        seen               => {},
        skipped            => {}
    };
    $state->{missing} = [
        sort map { $_->[0] }
            grep {
                   !Math::RiceMath::Paraxial->can( $_->[0] )
                || !Math::RiceMath::Paraxial->can( $_->[0] . '_f32' )
            } @table
    ];
    open my $fh, '<', $path or croak "Cannot read $path: $OS_ERROR";
    my @lines = <$fh>;
    close $fh or croak "Cannot close $path: $OS_ERROR";
    for my $line (@lines) {
        chomp $line;
        croak 'Row after END' if exists $state->{end};
        if ( $line =~ /\AEND[ ]([1-9][0-9]*)\z/xms ) {
            $state->{end} = 0 + $1;
            next;
        }
        check_row( $state, $line );
    }
    croak 'Missing END' if !exists $state->{end};
    my @required;
    for my $precision (qw(f64 f32)) {
        push @required, map {"$precision:$_->[0]"} @table;
    }
    $state->{unseen} = [ grep { !$state->{seen}{$_} } @required ];
    return $state;
}
1;
__END__
=head1 NAME

Replay - Native fixture transport replay through the public Perl API

=cut
