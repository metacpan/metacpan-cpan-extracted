package Replay;

use strict;
use warnings;

use Carp qw(croak);
use Exporter 'import';
use Math::RiceMath::FluidParticles ();

our @EXPORT_OK = qw(read_results hex_to_number number_to_hex replay_row function_names);

# How each function takes its fixture arguments. 'plain': every argument goes through as it is.
# 'law': arguments 0 and 1 are the law code and the shape, the rest follow.
# 'drag': as 'law', and the last Perl argument is a code ref that gives the drag of the same law.
my %KIND = map { $_ => 'law' } qw(drag_coefficient settling_velocity);
$KIND{$_} = 'drag' for qw(terminal_reynolds_number terminal_velocity);

my @PLAIN = qw(
    particle_reynolds_number packed_bed_reynolds_number archimedes_number
    stokes_drag_coefficient oseen_drag_coefficient schiller_naumann_drag_coefficient
    clift_gauvin_drag_coefficient haider_levenspiel_drag_coefficient morrison_drag_coefficient
    cheng_drag_coefficient khan_richardson_drag_coefficient swamee_ojha_drag_coefficient
    rouse_drag_coefficient haider_levenspiel_shape_drag_coefficient ganser_drag_coefficient
    ergun_minimum_fluidization_reynolds wen_yu_minimum_fluidization_reynolds
    chitester_minimum_fluidization_reynolds grace_minimum_fluidization_reynolds
    richardson_zaki_exponent garside_al_dibouni_exponent rowe_exponent
    hindered_settling_velocity expanded_bed_voidage ergun_pressure_gradient kta_pressure_gradient
    kozeny_carman_pressure_gradient ergun_superficial_velocity stokes_relaxation_time
    stokes_transient_velocity stokes_transient_distance stokes_terminal_velocity
);
$KIND{$_} = 'plain' for @PLAIN;

sub function_names {
    my @names = sort keys %KIND;
    return @names;
}

# Reads the result file: returns the list of R rows (array refs of 8 cells) and the END count.
sub read_results {
    my ($path) = @_;
    open my $in, '<', $path or croak "cannot read $path: $!";
    my @lines = <$in>;
    close $in or croak "cannot close $path: $!";
    my ( @rows, $end );
    for my $line (@lines) {
        chomp $line;
        croak 'a record follows END' if defined $end;
        if ( $line =~ /^END[ ](\d+)$/xms ) { $end = $1; next }
        my @cell = split /\t/xms, $line, -1;
        croak "bad fixture record: $line"  if @cell != 8 || $cell[0] ne 'R';
        croak "unknown precision $cell[1]" if $cell[1] ne 'f64' && $cell[1] ne 'f32';
        push @rows, \@cell;
    }
    croak 'no END record' if !defined $end;
    return ( \@rows, $end );
}

sub hex_to_number {
    my ($bits) = @_;
    return unpack 'd<', pack 'L<L<', hex substr( $bits, 8, 8 ), hex substr( $bits, 0, 8 );
}

sub number_to_hex {
    my ($number) = @_;
    return sprintf '%016x', unpack 'Q<', pack 'd<', $number;
}

# Calls the public sub for one R row. Returns [status, result bits, field] as the Rust side writes them.
sub replay_row {
    my ($row) = @_;
    my ( undef, $type, $name, undef, $encoded, undef, undef, undef ) = @{$row};
    my $kind   = $KIND{$name} // croak "no Perl function for $name";
    my $suffix = $type eq 'f32' ? '_f32' : q{};
    my $sub    = Math::RiceMath::FluidParticles->can( $name . $suffix )
        // croak "missing public sub $name$suffix";
    my @arg = map { hex_to_number($_) } split /,/xms, $encoded;
    if ( $kind ne 'plain' ) {
        my ( $code, $shape ) = splice @arg, 0, 2;
        my $law = [ int $code, $shape ];
        if ( $kind eq 'drag' ) {
            my $drag_sub = Math::RiceMath::FluidParticles->can( 'drag_coefficient' . $suffix );
            push @arg, sub { return $drag_sub->( $law, $_[0] ) };
        }
        else {
            unshift @arg, $law;
        }
    }
    my $value = eval { $sub->(@arg) };
    if ( my $error = $@ ) {
        croak "not a library error: $error"
            if !ref $error || !$error->isa('Math::RiceMath::FluidParticles::Error');
        my $field = $error->field;
        return [ $error->status, q{-}, ( defined $field && length $field ) ? $field : q{-} ];
    }
    return [ 0, number_to_hex($value), q{-} ];
}

1;

__END__

=head1 NAME

Replay - helpers of the fixture replay test

=head1 DESCRIPTION

Reads the file of Rust results and calls the public subs of
L<Math::RiceMath::FluidParticles> with the same arguments, so that the test can compare
the status, the result bits and the detail field.

=cut
