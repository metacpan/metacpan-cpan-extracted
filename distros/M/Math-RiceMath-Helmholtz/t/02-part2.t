package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use Math::RiceMath::Helmholtz        ();
use Math::RiceMath::Helmholtz::Error ();

# Given part 2, when loaded, then every precision has a callable, documented export.
is( scalar @Math::RiceMath::Helmholtz::EXPORT_OK, 74, 'seventy-four numerical exports' );
open my $pod_fh, '<', $INC{'Math/RiceMath/Helmholtz.pm'} or croak $!;
my $pod = do { local $/ = undef; <$pod_fh> };
close $pod_fh or croak $!;
for my $name (@Math::RiceMath::Helmholtz::EXPORT_OK) {
    ok( Math::RiceMath::Helmholtz->can($name), "$name callable" );
    like( $pod, qr/C<\Q$name\E>/xms, "$name documented" );
}

# Given a missing override, when invoked, then both search places are named.
{
    local $ENV{RICEMATH_HELMHOLTZ_LIB} = '/nonexistent/helmholtz-library';
    my $error = dies { Math::RiceMath::Helmholtz::surface_tension( [], 400, 300 ); };
    isa_ok( $error, ['Math::RiceMath::Helmholtz::Error::LibraryNotFound'] );
    like( "$error", qr/nonexistent.*fallback=.*target.*release/xms, 'both library places' );
}

# This stream comes from one run of Rust's fixture_results example by the gate.
# It contains Rust core bits, rather than values calculated by this Perl binding.
my @names = qw(alpha0 alphar power_terms gauss_terms nonanalytic_terms ancillary_pressure
    ancillary_liquid_density ancillary_vapor_density state density_pt flash_pt saturation_t
    saturation_p virial_b virial_c boyle_temperature surface_tension surface_tension_dt
    ancillary_pressure_dt ancillary_liquid_density_dt ancillary_vapor_density_dt sinh_cosh_terms
    double_exp_terms spinodal_densities ancillary_temperature saturation_p_from_ancillary);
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

sub check_result {
    my ( $row, $exception, $result ) = @_;
    my ( $name, $label, $k, $precision, $status, $field, $output ) = @{$row};
    if ($status) {
        my @classes = qw(Success InvalidInput NoValue NoConvergence NullPointer Panic UnknownError);
        isa_ok( $exception,
            [ 'Math::RiceMath::Helmholtz::Error::' . $classes[ $status % 256 ] ], $label );
        is( $exception->kind,  $status % 256, "$name kind" );
        is( $exception->field, $field,        "$name field" ) if $field ne '-';
        ok( length $exception->reason, "$name reason" );
        return 0;
    }
    else {
        is( $exception, undef, "$name success" );
        bail_out("binding failed: $exception") if $exception;
        my @values
            = ref $result
            ? map { $result->{$_} }
            split( /\s+/xms,
                   $k == 23 ? 'rho_v rho_l'              : $k == 12
                || $k == 25 ? 't rho_l rho_v iterations' : 'a a_d a_t a_dd a_dt a_tt' )
            : ($result);
        my @expected = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $output;
        my $format   = $precision == 24 ? 'f*' : 'd*';
        is( unpack( 'H*', pack( $format, @values ) ),
            unpack( 'H*', pack( $format, @expected ) ),
            "$name Rust bits"
        );
        return 1;
    }
}

sub replay {
    my ($stream) = @_;
SKIP: {
        skip 'FFI::Platypus unavailable', 1 if !eval { require FFI::Platypus; 1; };
        skip 'Run the gate to provide the Rust reference stream', 1 if !defined $stream;
        open my $fh, '<', $stream or croak $!;
        my @lines = <$fh>;
        close $fh or croak $!;
        my ( %seen, %errors );
        for my $line (@lines) {
            chomp $line;
            my ( $tag, $precision, $k, $label, $input, $output, $status, $field ) = split /\t/xms,
                $line;
            next if $tag ne 'R' || $k > 25 || $k >= 8 && $k <= 15 && $k != 9 && $k != 12;
            my @a    = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $input;
            my $name = $names[$k] . ( $precision == 24 ? '_f32' : q{} );
            my $sub  = Math::RiceMath::Helmholtz->can($name);
            my $result;
            my $exception = dies { $result = $sub->( arguments( $k, \@a ) ); };

            my $valid = check_result( [ $name, $label, $k, $precision, $status, $field, $output ],
                $exception, $result );
            if ($valid) { $seen{$name}{$input} = 1; }
            else        { $errors{$name}++; }
        }
        for my $name ( map { ( $_, $_ . '_f32' ) } @names[ 0 .. 7, 9, 12, 16 .. 25 ] ) {
            ok( scalar( keys %{ $seen{$name} // {} } ) >= 2, "$name has two valid inputs" );
            ok( $errors{$name},                              "$name has error coverage" );
        }
        my $error = dies {
            Math::RiceMath::Helmholtz::power_terms(
                [ map { { n => 1, d => 1, t => 1, l => 0, gamma => 0 } } 1 .. 65 ],
                1, 1 );
        };
        is( [ $error->status, $error->position, $error->expected, $error->found ],
            [ 257,            0,                64,               65 ],
            'array detail numbers and C position'
        );
        is( $error->index, undef, 'unset detail number absent' );

        # Given independent calls, when another call fails, then saved detail stays intact.
        my $later = dies { Math::RiceMath::Helmholtz::surface_tension( [], 400, -1 ); };
        isa_ok( $later, ['Math::RiceMath::Helmholtz::Error::InvalidInput'] );
        is( [ $error->field, $error->reason,                     $error->expected, $error->found ],
            [ 'terms',       'the array has more than 64 terms', 64,               65 ],
            'saved error owns its detail'
        );
        is( [ $later->expected, $later->found ], [ undef, undef ], 'no stale numeric detail' );
        is( $later->kind_name,                   'invalid_input',  'stable C kind name' );
        is( "$later",
            'invalid_input: t: must be finite, greater than 0 and at most t_crit',
            'error message'
        );
    }
    return;
}
replay( $ENV{RICEMATH_HELMHOLTZ_RESULTS} );
done_testing;
1;
