package Replay;
use 5.020;
use strict;
use warnings;
use Carp         qw(croak);
use English      qw(-no_match_vars);
use Scalar::Util qw(blessed);

my @names = qw(manning_discharge chezy_discharge critical_slope normal_depth
    chezy_normal_depth friction_slope gvf_slope standard_step_depth direct_step_length
    culvert_full_flow_loss culvert_outlet_control_headwater flow_area wetted_perimeter
    top_width hydraulic_radius centroid_depth froude_number critical_depth specific_energy
    alternate_depth specific_force sequent_depth jump_head_loss rectangular_weir_discharge
    v_notch_weir_discharge broad_crested_weir_discharge rectangular_weir_head
    culvert_full_flow_discharge culvert_outlet_control_discharge minimum_specific_energy
    energy_discharge max_discharge_at_energy profile_class standard_step_profile
    manning_roughness chezy_coefficient mean_boundary_shear_stress trapezoidal_weir_discharge
    trapezoidal_weir_head v_notch_weir_head);
my %functions;

for my $id ( 0 .. $#names ) {
    my $shape
        = $id == 9                   || $id == 10 || $id == 27 || $id == 28 ? 'culvert'
        : ( $id >= 23 && $id <= 26 ) || $id >= 37 ? q{}
        :                                           'section';
    $functions{ $names[$id] } = {
        shape    => $shape,
        integers => [ $shape eq 'culvert' ? 6 : $shape eq 'section' ? 4 : () ],
    };
}
push @{ $functions{direct_step_length}{integers} },    12;
push @{ $functions{standard_step_profile}{integers} }, 11;

sub function_names { return @names; }

sub results_path {
    my $path = $ENV{RICEMATH_FLUID_CHANNEL_RESULTS};
    croak 'RICEMATH_FLUID_CHANNEL_RESULTS must name the Rust fixture results file'
        if !defined $path || $path eq q{};
    return $path;
}

sub from_bits {
    my ($text) = @_;
    croak "Invalid f64 bits: $text" if $text !~ /\A[0-9a-f]{16}\z/xms;
    return unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H*', $text;
}

sub bits {
    my ( $value, $precision ) = @_;

    # The stream widens f32 to f64 before encoding; preserve signed zero as well.
    $value = unpack 'f<', pack 'L<', unpack 'L<', pack 'f<', $value
        if $precision eq 'f32';
    return sprintf '%016x', unpack 'Q<', pack 'd<', $value;
}

sub bit_list {
    my ($text) = @_;
    return () if $text eq '-';
    return map { from_bits($_) } split /,/xms, $text;
}

sub call_row {
    my ( $name, $precision, $text ) = @_;
    my $entry = $functions{$name};
    my @args  = bit_list($text);
    for my $position ( @{ $entry->{integers} } ) {
        croak "Invalid integer argument for $name"
            if !defined $args[$position] || $args[$position] != int $args[$position];
        $args[$position] = int $args[$position];
    }
    if ( $entry->{shape} ) {
        my @fields
            = $entry->{shape} eq 'section'
            ? qw(width bottom_width side_slope diameter kind)
            : qw(diameter span rise length n entrance_loss barrel);
        my %shape;
        @shape{@fields} = splice @args, 0, scalar @fields;
        unshift @args, \%shape;
    }
    if ( $name eq 'direct_step_length' ) {
        my $steps = pop @args;
        my @pair  = splice @args, -2;
        push @args, \@pair, $steps;
    }
    my @depths;
    if ( $name eq 'standard_step_profile' ) {
        my %reach;
        @reach{qw(discharge n slope k g)} = splice @args, 1, 5;
        my $count    = splice @args, 2, 1;
        my @stations = splice @args, 2, $count;
        @depths = splice @args, 2;
        croak 'Profile array length mismatch' if @depths != $count;
        splice @args, 1, 0, \%reach;
        push @args, \@stations, \@depths;
    }
    my $public   = $name . ( $precision eq 'f32' ? '_f32' : q{} );
    my $function = Math::RiceMath::FluidChannel->can($public)
        or croak "Missing public sub $public";
    my $value = eval { $function->(@args) };
    my $error = $EVAL_ERROR;
    if ($error) {
        croak $error if !blessed($error) || !$error->isa('Math::RiceMath::FluidChannel::Error');
        return ( $error->status, '-', $error->field || '-' );
    }
    my @out = $name eq 'standard_step_profile' ? @depths : ($value);
    return ( 0, @out ? join( ',', map { bits( $_, $precision ) } @out ) : '-', '-' );
}

sub difference {
    my ( $report, $message ) = @_;
    push @{ $report->{messages} }, $message if $report->{differences} < 10;
    $report->{differences}++;
    return;
}

sub replay {
    my ($path) = @_;
    require Math::RiceMath::FluidChannel;
    open my $stream, '<', $path or croak "Cannot read $path: $OS_ERROR";
    my @lines = <$stream>;
    close $stream or croak "Cannot close $path: $OS_ERROR";
    my $report = { count => 0, differences => 0, messages => [], seen => {} };
    for my $line (@lines) {
        chomp $line;
        croak 'Row after END' if defined $report->{end};
        if ( $line =~ /\AEND[ ]([0-9]+)\z/xms ) {
            $report->{end} = 0 + $1;
            next;
        }
        my @fields = split /\t/xms, $line, -1;
        croak 'Invalid R column count' if @fields != 8;
        my ( $tag, $precision, $id, $label, $args, $expected, $status, $field ) = @fields;
        croak 'Invalid R record'
            if $tag ne 'R'
            || $precision !~ /\Af(?:32|64)\z/xms
            || $id        !~ /\A(?:0|[1-9][0-9]*)\z/xms
            || $id > $#names
            || $status !~ /\A[0-9]+\z/xms;
        my $name = $names[$id];
        bit_list($expected);
        my ( $actual_status, $actual_bits, $actual_field ) = call_row( $name, $precision, $args );

        if ( $actual_status != $status || $actual_bits ne $expected || $actual_field ne $field ) {
            difference( $report,
                      "$precision $name $label: expected $status $expected $field; "
                    . "got $actual_status $actual_bits $actual_field" );
        }
        $report->{seen}{"$precision:$name"}++;
        $report->{count}++;
    }
    croak 'Missing END' if !defined $report->{end};
    return $report;
}
1;
__END__
=head1 NAME

Replay - Test-only reader for the native Rust fixture result stream

=cut
