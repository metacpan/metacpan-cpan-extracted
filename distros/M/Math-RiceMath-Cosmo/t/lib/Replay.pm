package Replay;

use strict;
use warnings;
use Carp                  qw(croak);
use Math::RiceMath::Cosmo ();

# The 32 dispatcher function names; each maps to the public sub of the same name.
my @functions = qw(
    model age angular_diameter_distance angular_diameter_distance_between
    comoving_distance comoving_distance_between comoving_kpc_per_arcmin comoving_volume
    critical_density dark_energy_density_scale dark_energy_w differential_comoving_volume
    distance_modulus e_function hubble_distance hubble_parameter
    hubble_time inv_e_function lookback_time luminosity_distance
    omega_curvature omega_dark_energy omega_matter omega_neutrino
    omega_photon proper_kpc_per_arcmin transverse_comoving_distance redshift_at_age
    redshift_at_comoving_distance redshift_at_distance_modulus
    redshift_at_lookback_time redshift_at_luminosity_distance
);
my @model_keys = qw(kind dark_energy h0 om0 ode0 t_cmb0 n_eff w0 wa);
my @model_out  = qw(h0 om0 ode0 ogamma0 onu0 or0 ok0 flat);

sub functions { return @functions }

# Given a float, return its 64 bits as 16 hex digits.
sub bits {
    my ($number) = @_;
    return sprintf '%016x', unpack 'Q<', pack 'd<', $number;
}

# Given 16 hex digits, return the float with those bits.
sub from_bits {
    my ($text) = @_;
    return unpack 'd<', scalar reverse pack 'H*', $text;
}

sub results_path {
    my $path = $ENV{RICEMATH_COSMO_RESULTS};
    croak 'RICEMATH_COSMO_RESULTS is not set: run through the prove step of tools/gate.sh'
        if !defined $path || $path eq q{};
    croak "RICEMATH_COSMO_RESULTS names a missing file: $path" if !-f $path;
    return $path;
}

# Read the results file: rows of R lines and the number of the END line.
sub read_results {
    my ($path) = @_;
    open my $in, '<', $path or croak "cannot read $path: $!";
    my @lines = <$in>;
    close $in or croak "cannot close $path: $!";
    my ( @rows, $end );
    my $line_number = 0;
    for my $line (@lines) {
        $line_number++;
        chomp $line;
        croak "row after END at line $line_number" if defined $end;
        if ( $line =~ /\AEND\ ([0-9]+)\z/x ) {
            $end = $1;
            next;
        }
        my @f = split /\t/x, $line, -1;
        if ( $f[0] eq 'R' ) {
            croak "bad R line $line_number: $line" if @f != 8;
            croak "unknown precision at line $line_number: $f[1]"
                if $f[1] ne 'f64' && $f[1] ne 'f32';
            my %row;
            @row{qw(tag precision name source args status results input)} = @f;
            push @rows, \%row;
        }
        else { croak "unknown line $line_number: $line" }
    }
    croak 'missing END line' if !defined $end;
    return { rows => \@rows, end => $end };
}

# Call the public sub for one R line; return status, result bits and detail field.
sub replay_row {
    my ($row)  = @_;
    my @args   = map { from_bits($_) } split /,/x, $row->{args};
    my @model  = splice @args, 0, scalar @model_keys;
    my %c      = zip_hash( \@model_keys, \@model );
    my $single = $row->{precision} eq 'f32';
    my $sub    = Math::RiceMath::Cosmo->can( $row->{name} . ( $single ? '_f32' : q{} ) )
        or croak "no public sub for $row->{name}";
    $c{kind}        = $c{kind} != 0 ? 1 : 0;
    $c{dark_energy} = ( $c{dark_energy} > 0 ? 1 : 0 ) + ( $c{dark_energy} > 1 ? 1 : 0 );
    my $value = eval { $sub->( \%c, @args ) };

    if ( my $error = $@ ) {
        croak "unexpected failure of $row->{name}: $error" if !ref $error;
        my $field = $error->kind_name eq 'invalid_input' ? $error->field : q{-};

        # The transcript records the core kind; C status also encodes the argument position.
        return { status => $error->kind, results => q{-}, input => $field };
    }
    my @out = ref $value ? map { $value->{$_} } @model_out : ($value);
    return { status => 0, results => ( join q{,}, map { bits($_) } @out ), input => q{-} };
}

sub zip_hash {
    my ( $keys, $values ) = @_;
    return map { ( $keys->[$_] => $values->[$_] ) } 0 .. $#{$keys};
}

1;

__END__

=head1 NAME

Replay - Test helper that replays fixture result lines through the Perl dist

=head1 DESCRIPTION

C<results_path> returns the file named by C<RICEMATH_COSMO_RESULTS> and dies when
it is unset. C<read_results> parses the C<R> and C<END> lines. C<replay_row> calls
the public sub of one line and returns the status, the result bits and the detail field.
C<bits> and C<from_bits> convert between a float and its 64 bits.

=cut
