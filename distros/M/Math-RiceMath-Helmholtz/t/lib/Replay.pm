package Replay;
use strict;
use warnings;
use Carp                      qw(croak);
use Math::RiceMath::Helmholtz ();

# Stream number: public sub, layout, integer argument positions, leading scalars.
my @functions = (
    [ 'alpha0',                               'ideal',       [],  0 ],
    [ 'alphar',                               'residual',    [],  0 ],
    [ 'power_terms',                          'power',       [],  2 ],
    [ 'gauss_terms',                          'gauss',       [],  2 ],
    [ 'nonanalytic_terms',                    'nonanalytic', [],  2 ],
    [ 'ancillary_pressure',                   'pair',        [],  3 ],
    [ 'ancillary_liquid_density',             'pair',        [],  3 ],
    [ 'ancillary_vapor_density',              'pair',        [],  3 ],
    [ 'state',                                'fluid',       [],  0 ],
    [ 'density_pt',                           'fluid',       [3], 0 ],
    [ 'flash_pt',                             'fluid',       [],  0 ],
    [ 'saturation_t',                         'fluid',       [],  0 ],
    [ 'saturation_p',                         'fluid',       [],  0 ],
    [ 'virial_b',                             'fluid',       [],  0 ],
    [ 'virial_c',                             'fluid',       [],  0 ],
    [ 'boyle_temperature',                    'fluid',       [],  0 ],
    [ 'surface_tension',                      'pair',        [],  2 ],
    [ 'surface_tension_dt',                   'pair',        [],  2 ],
    [ 'ancillary_pressure_dt',                'pair',        [],  3 ],
    [ 'ancillary_liquid_density_dt',          'pair',        [],  3 ],
    [ 'ancillary_vapor_density_dt',           'pair',        [],  3 ],
    [ 'sinh_cosh_terms',                      'hyperbolic',  [],  0 ],
    [ 'double_exp_terms',                     'double_exp',  [],  2 ],
    [ 'spinodal_densities',                   'fluid',       [],  0 ],
    [ 'ancillary_temperature',                'pair',        [],  4 ],
    [ 'saturation_p_from_ancillary',          'automatic',   [],  0 ],
    [ 'state_derived',                        'fluid',       [],  0 ],
    [ 'vaporization',                         'fluid',       [],  0 ],
    [ 'saturation_slopes',                    'fluid',       [],  0 ],
    [ 'flash_ph',                             'fluid',       [],  0 ],
    [ 'flash_ps',                             'fluid',       [],  0 ],
    [ 'flash_tq',                             'fluid',       [],  0 ],
    [ 'flash_pq',                             'fluid',       [],  0 ],
    [ 'flash_trho',                           'fluid',       [],  0 ],
    [ 'virial_b_dt',                          'fluid',       [],  0 ],
    [ 'joule_thomson_zero_density',           'fluid',       [],  0 ],
    [ 'joule_thomson_inversion_zero_density', 'fluid',       [],  0 ],
);
sub function_count { return scalar @functions; }

sub decode {
    my ($text) = @_;
    return () if $text eq '-';
    my @words = split /,/xms, $text, -1;
    for my $word (@words) {
        croak 'invalid result stream bits' if $word !~ /\A[0-9a-f]{16}\z/xms;
    }
    return map { unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H*', $_ } @words;
}

sub encode {
    my ( $precision, @values ) = @_;
    return '-' if !@values;

    # The stream represents f32 results widened exactly to f64, including integer outputs.
    @values = map { unpack 'f<', pack 'L<', unpack 'L<', pack 'f<', $_ } @values
        if $precision == 24;
    return join q{,}, map { unpack 'H*', pack 'Q>', unpack 'Q<', pack 'd<', $_ } @values;
}

sub read_rows {
    my ($source) = @_;
    croak 'RICEMATH_HELMHOLTZ_RESULTS must name the Rust fixture result stream' if !$source;
    open my $fh, '<', $source or croak "Cannot read RICEMATH_HELMHOLTZ_RESULTS: $!";
    my @lines = <$fh>;
    close $fh or croak $!;
    my ( @rows, $end );
    for my $line (@lines) {
        chomp $line;
        croak 'row after END' if defined $end;
        if ( $line =~ /\AEND[ ]([0-9]+)\z/xms ) { $end = 0 + $1; next; }
        my @row = split /\t/xms, $line, -1;
        croak 'invalid R line'    if @row != 8 || $row[0] ne 'R';
        croak 'invalid precision' if $row[1] ne '53' && $row[1] ne '24';
        croak 'invalid function number'
            if $row[2] !~ /\A[0-9]+\z/xms || $row[2] >= @functions;
        croak 'invalid status' if $row[6] !~ /\A[0-9]+\z/xms;
        decode( $row[4] );
        decode( $row[5] );
        push @rows, \@row;
    }
    croak 'END is missing'           if !defined $end;
    croak 'R count differs from END' if @rows != $end;
    return ( \@rows, $end );
}
my %fields = (
    power       => 'n d t l gamma',
    gauss       => 'n d t eta beta gamma epsilon',
    nonanalytic => 'n a b beta big_a big_b big_c big_d',
    planck      => 'v theta',
    pair        => 'n t',
    double_exp  => 'n d t ld gd lt gt'
);

sub take_hash {
    my ( $values, $keys ) = @_;
    my %hash;
    $hash{$_} = shift @{$values} for split /\s+/xms, $keys;
    return \%hash;
}

sub terms {
    my ( $values, $kind, $count ) = @_;
    my $width = scalar split /\s+/xms, $fields{$kind};
    $count //= @{$values} / $width;
    return [ map { take_hash( $values, $fields{$kind} ) } 1 .. $count ];
}

sub ideal {
    my ($values) = @_;
    my $hash = take_hash( $values, 'a1 a2 c' );
    my ( $np, $ne ) = splice @{$values}, 0, 2;
    $hash->{power}  = terms( $values, 'pair',   $np );
    $hash->{planck} = terms( $values, 'planck', $ne );
    return $hash;
}

sub residual {
    my ($values) = @_;
    my @counts   = splice @{$values}, 0, 3;
    return { map { $_ => terms( $values, $_, shift @counts ) } qw(power gauss nonanalytic) };
}

sub fluid {
    my ($values) = @_;
    my $hash = take_hash( $values, 't_red rho_red r molar_mass t_crit p_crit rho_crit rho_max' );
    $hash->{ideal}    = ideal($values);
    $hash->{residual} = residual($values);
    return $hash;
}

sub arguments {
    my ( $k, $a ) = @_;
    return ( ideal($a),    @{$a} ) if $k == 0;
    return ( residual($a), @{$a} ) if $k == 1;
    if ( $k >= 2 && $k <= 7 || $k >= 16 && $k <= 20 || $k == 22 ) {
        my @tail = splice @{$a}, 0, ( $k >= 5 && $k <= 7 || $k >= 18 && $k <= 20 ? 3 : 2 );
        my $kind
            = $k <= 4 ? (qw(power gauss nonanalytic))[ $k - 2 ] : $k == 22 ? 'double_exp' : 'pair';
        return ( terms( $a, $kind ), @tail );
    }
    if ( $k == 21 ) {
        my ( $tau, $nc ) = splice @{$a}, 0, 2;
        my $ns = @{$a} / 2 - $nc;
        return ( terms( $a, 'planck', $ns ), terms( $a, 'planck', $nc ), $tau );
    }
    if ( $k == 24 ) { my @tail = splice @{$a}, 0, 4; return ( terms( $a, 'pair' ), @tail ); }
    my $fluid = fluid($a);
    if ( $k == 25 ) {
        my ( $min, $p, $np ) = splice @{$a}, 0, 3;
        my $pressure = terms( $a, 'pair', $np );
        my $nl       = shift @{$a};
        return ( $fluid, $pressure, terms( $a, 'pair', $nl ), terms( $a, 'pair' ), $min, $p );
    }
    return ( $fluid, @{$a} );
}

sub result_values {
    my ( $k, $result ) = @_;
    return ($result) if !ref $result;
    my %keys = (
        0  => 'a a_d a_t a_dd a_dt a_tt',
        1  => 'a a_d a_t a_dd a_dt a_tt',
        2  => 'a a_d a_t a_dd a_dt a_tt',
        3  => 'a a_d a_t a_dd a_dt a_tt',
        4  => 'a a_d a_t a_dd a_dt a_tt',
        21 => 'a a_d a_t a_dd a_dt a_tt',
        22 => 'a a_d a_t a_dd a_dt a_tt',
        12 => 't rho_l rho_v iterations',
        25 => 't rho_l rho_v iterations',
        23 => 'rho_v rho_l',
        8  => 'p z u h s a g cv cp w dp_drho dp_dt ln_phi',
        11 => 'p rho_l rho_v iterations',
        26 => 'kappa_t alpha_p mu_jt kappa_s gamma kappa_isentropic',
        27 => 'sat_p sat_rho_l sat_rho_v sat_iterations dh ds dp_dt',
        28 =>
            'vap_sat_p vap_sat_rho_l vap_sat_rho_v vap_sat_iterations vap_dh vap_ds vap_dp_dt drho_l_dt drho_v_dt dh_l_dt dh_v_dt c_sat_l c_sat_v',
        29 => 't rho quality',
        30 => 't rho quality',
        31 => 't p rho_l rho_v rho u h s',
        32 => 't p rho_l rho_v rho u h s'
    );
    if ( $k == 10 ) {
        return ( $result->{phase}, $result->{rho}, map { $result->{ 'state_' . $_ } }
                split /\s+/xms,
            $keys{8} );
    }
    if ( $k == 33 ) {
        my $fields = $result->{phase} == 0 ? $keys{8} : $keys{31};
        my $prefix = $result->{phase} == 0 ? 'state_' : 'flash_';
        return (
            $result->{phase},
            $result->{phase} == 0 ? () : $result->{quality},
            map { $result->{ $prefix . $_ } } split /\s+/xms, $fields
        );
    }
    return map { $result->{$_} } split /\s+/xms, $keys{$k};
}

sub coefficient_position {
    my ( $layout, $field, $inputs ) = @_;
    if ( $layout eq 'pair' && $field eq 't' ) {
        return scalar( grep { !finite( $_->{t} ) || $_->{t} <= 0 } @{ $inputs->[0] } ) ? 0 : undef;
    }
    if ( $layout eq 'hyperbolic' && ( $field eq 'v' || $field eq 'theta' ) ) {
        for my $i ( 0, 1 ) {
            for my $term ( @{ $inputs->[$i] } ) {
                return 2 * $i
                    if !finite( $term->{$field} )
                    || $field eq 'theta' && $term->{$field} <= 0;
            }
        }
        croak 'no invalid hyperbolic coefficient';
    }
    my $keys = $fields{$layout} // q{};
    return scalar( grep { $_ eq $field } split /\s+/xms, $keys ) ? 0 : undef;
}

sub finite {
    my ($value) = @_;
    return $value == $value
        && abs($value) != unpack( 'd<', pack 'Q<', unpack( 'Q>', pack 'H*', '7ff0000000000000' ) );
}

sub c_status {
    my ( $row, $inputs ) = @_;
    my ( $number, $status, $field ) = @{$row}[ 2, 6, 7 ];
    return $status if $status % 256 != 1;
    my ( undef, $layout, undef, $scalars ) = @{ $functions[$number] };
    my %vapor = ( 11 => 3, 12 => 4, 27 => 3, 28 => 3, 31 => 4, 32 => 5, 33 => 4 );
    my $position
        = $field eq 'rho_v0'
        ? $vapor{$number}
        : coefficient_position( $layout, $field, $inputs );
    if ( !defined $position ) {
        my $slot = int( $status / 256 ) - 1;
        return $status if $slot < 0;
        my @positions
            = $scalars                ? ( 2 .. $scalars + 1, 0 )
            : $layout eq 'hyperbolic' ? ( 4, 0, 2 )
            : $layout eq 'automatic'  ? ( 0, 7, 8, 1, 3, 5 )
            :                           ();
        return $status if !@positions;
        $position = $positions[$slot];
        croak 'invalid logical status position' if !defined $position;
    }
    return 1 + 256 * ( $position + 1 );
}

sub compare_call {
    my ($row) = @_;
    my ( undef, $precision, $number, $label, $args, $expected, undef, $field ) = @{$row};
    my @inputs = arguments( $number, [ decode($args) ] );
    $inputs[$_] = int $inputs[$_] for @{ $functions[$number][2] };
    my $status = c_status( $row, \@inputs );
    my $name   = $functions[$number][0] . ( $precision == 24 ? '_f32' : q{} );
    my $sub    = Math::RiceMath::Helmholtz->can($name) or croak "missing public sub $name";
    my ( $got, $code, $detail ) = ( '-', 0, '-' );
    my $success
        = eval { $got = encode( $precision, result_values( $number, $sub->(@inputs) ) ); 1; };

    if ( !$success ) {
        my $error = $@;
        croak $error if !ref $error || !$error->isa('Math::RiceMath::Helmholtz::Error');
        $code   = $error->status;
        $detail = $error->field || '-';
    }
    return if $got eq $expected && $code == $status && $detail eq $field;
    return "$label $precision/$name: got $got $code $detail; expected $expected $status $field";
}
1;
__END__
=head1 NAME

Replay - Decode and replay the native Rust fixture result stream

=head1 DESCRIPTION

Test helper for the public Perl API. Validates the R/END stream, decodes nested
caller coefficients, maps logical status positions to C argument positions, and
compares result bits and error fields without calling private binding helpers.

=cut
