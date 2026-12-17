package Replay;

use strict;
use warnings;

use Carp                     qw(croak);
use English                  qw( -no_match_vars );
use Scalar::Util             qw(blessed);
use Math::RiceMath::Thinfilm ();

# Native function ID order. I marks integer arguments; M and A carry integer counts.
# C complex, L layer, V triple, T scalar, M layer list, A spectrum.
my @FUNCTIONS = (
    [ 'normal_index',                   'CT' ],
    [ 'fresnel_reflection',             'ICCT' ],
    [ 'fresnel_transmission',           'ICCT' ],
    [ 'interface_reflectance',          'ICCT' ],
    [ 'interface_transmittance',        'ICCT' ],
    [ 'brewster_angle',                 'TT' ],
    [ 'critical_angle',                 'TT' ],
    [ 'refraction_angle',               'TTT' ],
    [ 'film_reflection',                'ITLCTT' ],
    [ 'film_transmission',              'ITLCTT' ],
    [ 'film_reflectance',               'ITLCTT' ],
    [ 'film_transmittance',             'ITLCTT' ],
    [ 'internal_transmittance',         'LTT' ],
    [ 'cascade_reflectance',            'TTTTTT' ],
    [ 'cascade_transmittance',          'TTTTT' ],
    [ 'slab_reflectance',               'ITLTTT' ],
    [ 'slab_transmittance',             'ITLTTT' ],
    [ 'pseudo_dielectric',              'CCTT' ],
    [ 'quarter_wave_thickness',         'TTT' ],
    [ 'bragg_reflectance',              'TTITT' ],
    [ 'bragg_bandwidth',                'TT' ],
    [ 'ellipsometric_angles',           'CC' ],
    [ 'chromaticity',                   'V' ],
    [ 'cielab',                         'VV' ],
    [ 'stack_reflection',               'ITMCTT' ],
    [ 'stack_transmission',             'ITMCTT' ],
    [ 'stack_reflectance',              'ITMCTT' ],
    [ 'stack_transmittance',            'ITMCTT' ],
    [ 'stack_absorptance',              'ITMCTT' ],
    [ 'tristimulus',                    'AAAA' ],
    [ 'tir_phase_shifts',               'TTT' ],
    [ 'tir_phase_difference',           'TTT' ],
    [ 'penetration_depth',              'TTTT' ],
    [ 'xyz_from_cielab',                'VV' ],
    [ 'cielch',                         'V' ],
    [ 'delta_e76',                      'VV' ],
    [ 'delta_e2000',                    'VV' ],
    [ 'stack_ellipsometric_angles',     'TMCTT' ],
    [ 'rho_from_angles',                'TT' ],
    [ 'ellipsometric_nsc',              'TT' ],
    [ 'pseudo_dielectric_from_angles',  'TTTT' ],
    [ 'film_phase_thickness',           'TLTT' ],
    [ 'film_extremum_wavelength',       'TTTTT' ],
    [ 'film_thickness_from_fringes',    'TTTTT' ],
    [ 'incoherent_stack_reflectance',   'ITMTTT' ],
    [ 'incoherent_stack_transmittance', 'ITMTTT' ],
    [ 'incoherent_stack_absorptance',   'ITMTTT' ],
    [ 'ideal_ar_index',                 'TT' ],
    [ 'quarter_wave_ar_reflectance',    'TTT' ],
    [ 'v_coat_thicknesses',             'TTTTT' ],
    [ 'stack_layer_absorptance',        'ITMCTTI' ],
    [ 'stack_layer_absorptances',       'ITMCTT' ],
    [ 'stack_flux_at',                  'ITMCTTIT' ],
    [ 'stack_absorption_density',       'ITMCTTIT' ],
    [ 'rough_reflection',               'ICCTTT' ],
    [ 'debye_waller_reflection',        'ICCTTT' ],
    [ 'rough_transmission',             'ICCTTT' ],
    [ 'rough_interface_reflectance',    'ICCTTT' ],
);
my %TABLE;
for my $entry (@FUNCTIONS) {
    my ( $name, $layout ) = @{$entry};
    $TABLE{$name} = [
        Math::RiceMath::Thinfilm->can($name), Math::RiceMath::Thinfilm->can("${name}_f32"),
        $layout
    ];
}

sub function_names {
    return map { $_->[0] } @FUNCTIONS;
}

sub from_bits {
    my ($word) = @_;
    croak "Invalid float word: $word" if $word !~ m{\A[0-9a-f]{16}\z}xms;
    return unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H16', $word;
}

sub bits { my ($value) = @_; return sprintf '%016x', unpack 'Q<', pack 'd<', $value }

sub bits_f32 { my ($value) = @_; return sprintf '%08x', unpack 'L<', pack 'f<', $value }

sub numbers {
    my ($text) = @_;
    return () if $text eq '-';
    return map { from_bits($_) } split /;/xms, $text, -1;
}

sub take {
    my ( $wire, $count ) = @_;
    croak 'Short wire arguments' if $count < 0 || $count > @{$wire};
    return splice @{$wire}, 0, $count;
}

sub integer {
    my ($wire)  = @_;
    my ($value) = take( $wire, 1 );
    croak 'Invalid wire integer' if $value < 0 || $value != int $value;
    return int $value;
}

sub layer {
    my ($wire) = @_;
    my ( $re, $im, $thickness ) = take( $wire, 3 );
    return { index => [ $re, $im ], thickness => $thickness };
}

sub arguments {
    my ( $layout, $text ) = @_;
    my @wire = numbers($text);
    my @args;
    my $spectra = 0;
    for my $kind ( split //xms, $layout ) {
        if ( $kind eq 'M' ) {
            my $count = integer( \@wire );
            croak 'Short layer list' if $count > @wire / 3;
            push @args, [ map { layer( \@wire ) } 1 .. $count ];
            next;
        }
        if ( $kind eq 'A' ) {
            my $count = ++$spectra < 4 ? integer( \@wire ) : scalar @wire;
            push @args, [ take( \@wire, $count ) ];
            next;
        }
        if ( $kind eq 'I' ) { push @args, integer( \@wire ); next }
        if ( $kind eq 'L' ) { push @args, layer( \@wire );   next }
        if ( $kind eq 'C' || $kind eq 'V' ) {
            push @args, [ take( \@wire, $kind eq 'C' ? 2 : 3 ) ];
            next;
        }
        push @args, take( \@wire, 1 );
    }
    croak 'Unused wire arguments' if @wire;
    return \@args;
}

sub load_rows {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $OS_ERROR";
    my @lines = <$handle>;
    close $handle or croak "Cannot close $path: $OS_ERROR";
    my ( @rows, $end );
    for my $line (@lines) {
        chomp $line;
        croak 'Row after END or duplicate END' if defined $end;
        if ( $line =~ m{\AEND[ ]([0-9]+)\z}xms ) { $end = 0 + $1; next }
        my @columns = split /\t/xms, $line, -1;
        croak 'Malformed R row' if @columns != 8;
        my ( $tag, $precision, $id, $label, $args, $expected, $status, $field ) = @columns;
        croak 'Invalid row tag or precision'
            if $tag ne 'R' || ( $precision ne 'f64' && $precision ne 'f32' );
        croak 'Unknown function ID' if $id     !~ m{\A[0-9]+\z}xms || $id >= @FUNCTIONS;
        croak 'Invalid status'      if $status !~ m{\A[0-9]+\z}xms;
        my ( $name, $layout ) = @{ $FUNCTIONS[$id] };
        my @validated = numbers($expected);
        push @rows,
            {
            precision => $precision,
            name      => $name,
            label     => $label,
            args      => arguments( $layout, $args ),
            expected  => $expected,
            status    => 0 + $status,
            field     => $field,
            };
    }
    croak 'Missing END' if !defined $end;
    return ( \@rows, $end );
}

sub c_status {
    my ($row)    = @_;
    my $position = int( $row->{status} / 256 );
    my $kind     = $row->{status} & 255;

    # These trailing layer/depth arguments have no position in the C shared input list.
    my %unpositioned
        = map { $_ => 1 } qw(stack_layer_absorptance stack_flux_at stack_absorption_density);
    return $kind if $position > 6 && $unpositioned{ $row->{name} };

    # The C ABI inserts layers_len after each layer slice.
    my $prefix  = substr $TABLE{ $row->{name} }[2], 0, $position ? $position - 1 : 0;
    my $lengths = $prefix =~ tr/M/M/;
    return $kind + 256 * ( $position + $lengths );
}

sub compare_call {
    my ($row) = @_;
    my $function = $TABLE{ $row->{name} }[ $row->{precision} eq 'f32' ? 1 : 0 ];
    my ( $status, $field, $encoded ) = ( 0, '-', '-' );
    my $ok = eval {
        my $result = $function->( @{ $row->{args} } );
        my @values
            = ref $result eq 'HASH'  ? @{$result}{qw(re im)}
            : ref $result eq 'ARRAY' ? @{$result}
            :                          ($result);
        $encoded = @values ? join( ';', map { bits($_) } @values ) : '-';
        1;
    };
    if ( !$ok ) {
        my $error = $EVAL_ERROR;
        croak $error if !blessed($error) || !$error->isa('Math::RiceMath::Thinfilm::Error');
        $status = $error->status;
        $field  = $error->field || '-';
    }
    my $expected_status = c_status($row);
    return
        if $status == $expected_status && $field eq $row->{field} && $encoded eq $row->{expected};
    return "$row->{precision} $row->{name} $row->{label}: "
        . "expected $expected_status/$row->{expected}/$row->{field}, got $status/$encoded/$field";
}

1;

__END__

=head1 NAME

Replay - Test helper for the native thin-film fixture result stream

=head1 DESCRIPTION

Reads strict R/END framing, groups scalar wire values into public Perl arguments,
and compares results as widened f64 bits, C status codes and error detail fields.
The table follows the native function IDs and accounts for C slice-length arguments.
C<bits_f32> exposes the underlying single-precision word for bit-helper checks.

=cut
