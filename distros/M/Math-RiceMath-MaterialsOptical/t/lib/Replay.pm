package Replay;
use strict;
use warnings;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use Math::RiceMath::MaterialsOptical;

# Native function numbers, argument shapes and integer positions in the decoded input.
# A numeric shape keeps that many scalar arguments and puts the tail in a flat slice.
our @NAMES = qw(brendel_bormann cauchy conrady herzberger cauchy_derivatives
    conrady_derivatives herzberger_derivatives group_index group_velocity_dispersion
    dispersion_parameter abbe_number gas retro exotic gas_derivatives retro_derivatives
    exotic_derivatives parse_formula parse_tabulated nk_from_permittivity permittivity_from_nk
    absorption_coefficient photon_energy_ev wavelength_um extinction_coefficient wavenumber_per_cm
    wavelength_from_wavenumber_um frequency_thz wavelength_from_frequency_um drude tauc_lorentz
    lorentz drude_lorentz polynomial polynomial_derivatives sellmeier sellmeier2
    sellmeier_derivatives formula4 formula4_derivatives evaluate material find refractive_index
    interpolate_nk kk_eps1);
my %SHAPE = (
    brendel_bormann        => 4,
    cauchy                 => 2,
    cauchy_derivatives     => 2,
    herzberger             => 1,
    herzberger_derivatives => 1,
    gas                    => 2,
    gas_derivatives        => 2,
    retro                  => 1,
    retro_derivatives      => 1,
    exotic                 => 1,
    exotic_derivatives     => 1,
    lorentz                => 2,
    drude_lorentz          => 4,
    polynomial             => 2,
    polynomial_derivatives => 2,
    sellmeier              => 2,
    sellmeier2             => 2,
    sellmeier_derivatives  => 2,
    formula4               => 1,
    formula4_derivatives   => 1,
    interpolate_nk         => 1,
    kk_eps1                => 2,
);
my %INTEGERS = (
    evaluate         => [0],
    material         => [0],
    refractive_index => [0],
    parse_tabulated  => [0]
);
my %TABLE = map {
    $_ => {
        call     => Math::RiceMath::MaterialsOptical->can($_),
        f32      => Math::RiceMath::MaterialsOptical->can( $_ . '_f32' ),
        shape    => $SHAPE{$_},
        integers => $INTEGERS{$_} || [],
    }
} @NAMES;

sub results_path {
    my $value = $ENV{RICEMATH_MATERIALS_OPTICAL_RESULTS};
    croak 'RICEMATH_MATERIALS_OPTICAL_RESULTS must name the Rust core fixture results file'
        if !defined $value || !length $value;
    return $value;
}

sub read_rows {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my @lines = <$fh>;
    close $fh or croak "$path: $!";
    my ( @rows, $end );
    for my $line (@lines) {
        chomp $line;
        if ( $line =~ /\AEND\ ([0-9]+)\z/smx ) {
            croak 'duplicate END' if defined $end;
            $end = 0 + $1;
            next;
        }
        croak 'row after END' if defined $end;
        my @row = split /\t/smx, $line, -1;
        croak 'invalid R row'
            if @row != 8
            || $row[0] ne 'R'
            || $row[1] !~ /\Af(?:32|64)\z/smx
            || $row[2] !~ /\A[0-9]+\z/smx
            || $row[2] > $#NAMES
            || $row[3] !~ /\A[1-9][0-9]*\z/smx
            || $row[6] !~ /\A[0-9]+\z/smx;
        push @rows, \@row;
    }
    croak 'missing END' if !defined $end;
    return ( \@rows, $end );
}

sub words {
    my ($bits) = @_;
    return () if $bits eq q{-};
    my @words;
    for my $hex ( split /,/smx, $bits ) {
        croak "invalid bits: $hex" if $hex !~ /\A[0-9a-f]{16}\z/smx;
        push @words, unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H16', $hex;
    }
    return @words;
}

sub bits {
    my ( $f32, @values ) = @_;
    return q{-} if !@values;
    return join q{,}, map {
        $f32
            ? sprintf( '%08x',  unpack 'L<', pack 'f<', $_ )
            : sprintf( '%016x', unpack 'Q<', pack 'd<', $_ )
    } @values;
}

sub arguments {
    my ( $name, $type, @raw ) = @_;
    $raw[$_] = int $raw[$_] for @{ $TABLE{$name}{integers} };
    return ( pack 'C*', @raw ) if $name eq 'parse_formula' || $name eq 'find';
    if ( $name eq 'parse_tabulated' ) {
        my $capacity = shift @raw;
        return ( pack( 'C*', @raw ), $capacity );
    }
    return ( { re => $raw[0], im => $raw[1] } ) if $name eq 'nk_from_permittivity';
    if ( $name eq 'evaluate' ) {
        my ( $formula, $lambda ) = splice @raw, 0, 2;
        return ( $formula, [@raw], $lambda );
    }
    if ( $name eq 'refractive_index' ) {
        my $lookup = $TABLE{material}{ $type eq 'f32' ? 'f32' : 'call' };
        my $entry  = $lookup->( $raw[0] );
        croak "no material for index $raw[0]" if !defined $entry;
        return ( $entry, $raw[1] );
    }
    my $head = $TABLE{$name}{shape};
    return @raw if !defined $head;
    my @head = splice @raw, 0, $head;
    return ( @head, [@raw] );
}

sub flatten {
    my ( $name, $result ) = @_;
    return (0) if !defined $result;
    if ( $name eq 'parse_tabulated' ) {
        return ( scalar @{$result}, map { @{$_} } @{$result} );
    }
    return @{$result}                       if ref $result eq 'ARRAY';
    return ($result)                        if ref $result ne 'HASH';
    return ( $result->{re}, $result->{im} ) if exists $result->{re};
    if ( $name eq 'parse_formula' ) {
        return (
            $result->{formula},
            @{ $result->{range_um} },
            @{ $result->{coefficients} },
            $result->{count}, unpack( 'C*', $result->{references} )
        );
    }
    return (
        1,
        $result->{formula},
        @{ $result->{range_um} },
        scalar @{ $result->{coefficients} },
        @{ $result->{coefficients} },
        length $result->{name},
        unpack( 'C*', $result->{name} ),
        unpack( 'C*', $result->{references} )
    );
}

sub compare {
    my ($row) = @_;
    my ( undef, $type, $function, $id, $input, $expected, $status, $field ) = @{$row};
    my $name = $NAMES[$function];
    my $call = $TABLE{$name}{ $type eq 'f32' ? 'f32' : 'call' };
    my ( $actual, $error );
    my $ok = eval {
        $actual = $call->( arguments( $name, $type, words($input) ) );
        1;
    };
    $error = $@ if !$ok;
    my ( $got_status, $got_field, @values ) = ( 0, q{-} );
    if ( !$ok ) {
        return "$type $name case $id: unexpected error $error"
            if !blessed($error) || !$error->isa('Math::RiceMath::MaterialsOptical::Error');
        $got_status = $error->status;
        $got_field  = length $error->field ? $error->field : q{-};
    }
    else {
        @values = flatten( $name, $actual );
    }

    # Native f32 outputs are widened to f64 in the result file. Compare at their native width;
    # material lookup metadata always uses f64, including the f32 public lookup variants.
    my $f32  = $type eq 'f32' && $name ne 'material' && $name ne 'find';
    my $got  = bits( $f32, @values );
    my $want = bits( $f32, words($expected) );
    return if $got_status == $status && $got_field eq $field && $got eq $want;
    return "$type $name case $id: status $got_status/$status, field $got_field/$field, "
        . "bits $got/$want";
}

1;
__END__

=head1 NAME

Replay - test adapter for native fixture result rows

=cut
