package Replay;
use strict;
use warnings;
use Carp         qw(croak);
use English      qw(-no_match_vars);
use Scalar::Util qw(blessed);

# Native function-number order. d is a real; p groups four phase properties.
# No current public function has integer arguments; the last column reserves their positions.
my @table = map { [ ( split /:/x ), [] ] } qw(
    homogeneous_void_fraction:dp homogeneous_density:dp mcadams_viscosity:dp
    lockhart_martinelli_xtt:dp slip_void_fraction:dpd zivi_void_fraction:dp
    chisholm_void_fraction:dp smith_void_fraction:dp armand_void_fraction:dp
    lockhart_martinelli_void_fraction:dp martinelli_parameter:dd
    chisholm_liquid_multiplier:dd chisholm_gas_multiplier:dd
    lockhart_martinelli_gradient:ddd equilibrium_quality:ddd
    two_phase_froude_number:dddd two_phase_weber_number:dddd friction_gradient:dddd
    muller_steinhagen_heck_gradient:ddd superficial_gas_velocity:dpd
    superficial_liquid_velocity:dpd slip_quality:dpd slip_ratio:ddp
    friedel_multiplier:dpdddddd void_weighted_density:dp momentum_density:ddp
    hydrostatic_gradient:dpdd gas_velocity:ddpd liquid_velocity:ddpd
    drift_flux_void_fraction:dpddd rouhani_axelsson_void_fraction:dpddd
    chisholm_b_coefficient:dd chisholm_b_multiplier:dddd chisholm_b_gradient:dddd
    drift_flux_quality:dpddd total_superficial_velocity:dpd fauske_void_fraction:dp
    huq_loth_void_fraction:dp baroczy_void_fraction:dp gronnerud_multiplier:dpddd
    gronnerud_gradient:dpdddd gregory_scott_void_fraction:dp
    nicklin_wilkes_davidson_void_fraction:dpddd dix_void_fraction:dpddd
    rouhani_axelsson_2_void_fraction:dpdddd acceleration_pressure_change:dddpddp
    homogeneous_acceleration_pressure_change:ddpdp
);

sub function_names {
    return map { $_->[0] } @table;
}

sub real {
    my ($pattern) = @_;
    croak "bad f64 bit pattern: $pattern" if $pattern !~ /\A[0-9a-f]{16}\z/x;
    return unpack q{d<}, pack q{Q<}, unpack q{Q>}, pack q{H*}, $pattern;
}

sub bits {
    my ($value) = @_;
    return sprintf q{%016x}, unpack q{Q<}, pack q{d<}, $value;
}

sub bits_f32 {
    my ($value) = @_;
    return sprintf q{%08x}, unpack q{L<}, pack q{f<}, $value;
}

sub decode_line {
    my ($line)  = @_;
    my @columns = split /\t/x, $line, -1;
    croak q{R line must have eight columns} if @columns != 8 || $columns[0] ne q{R};
    my ( undef, $precision, $id, $label, $input, $expected, $status, $field ) = @columns;
    croak q{bad precision} if $precision ne q{f64} && $precision ne q{f32};
    croak q{unknown function number}
        if $id !~ /\A[0-9]+\z/x || $id >= @table;
    croak q{bad status} if $status !~ /\A[0-9]+\z/x;
    if ( $expected ne q{-} ) {
        real($_) for split /[ ]/x, $expected;
    }
    return {
        precision => $precision,
        function  => $id,
        label     => $label,
        arguments => [ map { real($_) } split /[ ]/x, $input ],
        expected  => $expected,
        status    => $status,
        field     => $field,
    };
}

sub read_results {
    my $path = $ENV{RICEMATH_FLUID_TWOPHASE_RESULTS};
    croak q{RICEMATH_FLUID_TWOPHASE_RESULTS is not set} if !defined $path || !length $path;
    open my $handle, q{<}, $path or croak "cannot open results $path: $OS_ERROR";
    my @lines = <$handle>;
    close $handle or croak "cannot close results: $OS_ERROR";
    my ( @rows, $end );
    for my $line (@lines) {
        chomp $line;
        croak q{END must be the final line} if defined $end;
        if ( $line =~ /\AEND[ ]([0-9]+)\z/x ) {
            $end = $1;
        }
        else {
            push @rows, decode_line($line);
        }
    }
    croak q{missing END count} if !defined $end;
    return ( \@rows, $end );
}

sub public_call {
    my ($row) = @_;
    my ( $name, $kinds, $integers ) = @{ $table[ $row->{function} ] };
    $name .= q{_f32} if $row->{precision} eq q{f32};
    my @values = @{ $row->{arguments} };
    my @arguments;
    for my $kind ( split //x, $kinds ) {
        if ( $kind eq q{p} ) {
            croak q{missing phase values} if @values < 4;
            my %phases;
            @phases{qw(rho_liquid rho_gas mu_liquid mu_gas)} = splice @values, 0, 4;
            push @arguments, \%phases;
        }
        else {
            croak q{missing real argument} if !@values;
            push @arguments, shift @values;
        }
    }
    croak q{extra arguments} if @values;
    $arguments[$_] = int $arguments[$_] for @{$integers};
    my $function = Math::RiceMath::FluidTwophase->can($name);
    croak "missing public sub $name" if !$function;
    return $function->(@arguments);
}

sub compare_call {
    my ($row) = @_;
    my ( $value, $error );
    {
        local $EVAL_ERROR = undef;
        my $success = eval { $value = public_call($row); 1 };
        $error = $EVAL_ERROR if !$success;
    }
    my ( $status, $field, $got ) = ( 0, q{-}, q{-} );
    if ( defined $error ) {
        croak $error
            if !blessed($error) || !$error->isa(q{Math::RiceMath::FluidTwophase::Error});
        $status = $error->status;
        $field  = length $error->field ? $error->field : q{-};
    }
    else {
        $got = bits($value);
        if ( $row->{precision} eq q{f32} && $row->{expected} ne q{-} ) {
            return q{f32 result bits differ}
                if bits_f32($value) ne bits_f32( real( $row->{expected} ) );
        }
    }
    return "want $row->{status}/$row->{expected}/$row->{field}, got $status/$got/$field"
        if $status != $row->{status} || $got ne $row->{expected} || $field ne $row->{field};
    return;
}
1;
__END__
=head1 NAME

Replay - Test helper for native fixture results

=head1 DESCRIPTION

Reads the file named by RICEMATH_FLUID_TWOPHASE_RESULTS. Each R record holds
precision, function number, label, f64 input bits, widened result bits, status
and detail field. A single final END record gives the row count. Calls only
public Perl subs, grouping phase properties and selecting the f32 twin.

=cut
