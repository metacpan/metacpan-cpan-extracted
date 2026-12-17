package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use Math::RiceMath::Helmholtz ();

my %names = (
    8  => 'state',
    10 => 'flash_pt',
    11 => 'saturation_t',
    13 => 'virial_b',
    14 => 'virial_c',
    15 => 'boyle_temperature',
    26 => 'state_derived',
    27 => 'vaporization',
    28 => 'saturation_slopes',
    29 => 'flash_ph',
    30 => 'flash_ps',
    31 => 'flash_tq',
    32 => 'flash_pq',
    33 => 'flash_trho',
    34 => 'virial_b_dt',
    35 => 'joule_thomson_zero_density',
    36 => 'joule_thomson_inversion_zero_density'
);

# Given part 3, when loaded, then every precision has a documented export.
open my $pod_fh, '<', $INC{'Math/RiceMath/Helmholtz.pm'} or croak $!;
my $pod = do { local $/ = undef; <$pod_fh> };
close $pod_fh or croak $!;
is( scalar @Math::RiceMath::Helmholtz::EXPORT_OK, 74, 'all numerical exports' );
for my $name (@Math::RiceMath::Helmholtz::EXPORT_OK) {
    ok( Math::RiceMath::Helmholtz->can($name), "$name callable" );
    like( $pod, qr/C<\Q$name\E>/xms, "$name documented" );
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

sub result_values {
    my ( $k, $result ) = @_;
    return ($result) if !ref $result;
    my %keys = (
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

sub check_error {
    my ( $error, $status, $field, $name ) = @_;
    my @classes = qw(Success InvalidInput NoValue NoConvergence NullPointer Panic UnknownError);
    isa_ok( $error, [ 'Math::RiceMath::Helmholtz::Error::' . $classes[ $status % 256 ] ], $name );
    is( $error->status,   $status,       "$name C status" );
    is( $error->kind,     $status % 256, "$name kind" );
    is( $error->position, $status >= 256 ? int( $status / 256 ) - 1 : undef,  "$name C position" );
    is( $error->field,    $field eq '-'  ? q{}                      : $field, "$name field" );
    ok( length $error->reason, "$name reason" );
    is( [ map { $error->$_ } qw(expected found index expected_value found_value) ],
        [ (undef) x 5 ],
        "$name unset numeric details"
    );
    return;
}

# Given invalid inputs in each module, when called, then C detail is preserved.
sub module_errors {
    my ($fluid) = @_;
    my %tail = ( 8 => [1], 10 => [300], 11 => [ 2, 1 ], 34 => [], 35 => [], 36 => [4000] );
    for my $k ( sort { $a <=> $b } keys %tail ) {
        for my $suffix ( q{}, '_f32' ) {
            my $name  = $names{$k} . $suffix;
            my $sub   = Math::RiceMath::Helmholtz->can($name);
            my @args  = ( $fluid, -1, @{ $tail{$k} } );
            my $error = dies { $sub->(@args); };
            my $field = $k == 10 ? 'p' : $k == 36 ? 't_lo' : 't';
            check_error( $error, 513, $field, $name );
            is( $error->reason, 'must be finite and greater than 0', "$name exact reason" );
        }
    }
    return;
}

sub check_values {
    my ( $precision, $k, $result, $output, $name ) = @_;
    my @actual   = result_values( $k, $result );
    my @expected = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $output;
    my $format   = $precision == 24 ? 'f' : 'd';
    is( scalar @actual, scalar @expected, "$name result width" );

    for my $i ( 0 .. $#expected ) {
        ok( defined $actual[$i], "$name field $i present" ) or next;
        if ( $expected[$i] != $expected[$i] ) {
            ok( $actual[$i] != $actual[$i], "$name absent quality is NaN" );
        }
        else {
            is( unpack( 'H*', pack( $format, $actual[$i] ) ),
                unpack( 'H*', pack( $format, $expected[$i] ) ),
                "$name field $i Rust bits"
            );
        }
    }
    return;
}

sub c_status {
    my ( $k, $field, $status ) = @_;

    # The stream uses logical Rust names; C aliases identify pointer positions.
    my %vapor_position = ( 11 => 3, 28 => 3, 31 => 4, 32 => 5, 33 => 4 );
    if ( $field eq 'rho_v0' && exists $vapor_position{$k} ) {
        $status = $status % 256 + 256 * ( $vapor_position{$k} + 1 );
    }
    if ( $k == 28 && $field eq 'rho_l0' ) { $status = $status % 256 + 768; }
    return $status;
}

# Given the gate's one run of Rust fixture_results, when called through Perl,
# then both precisions return the Rust core bits (f32 compared via pack 'f').
sub replay {
    my ($stream) = @_;
SKIP: {
        skip 'FFI::Platypus unavailable',          1 if !eval { require FFI::Platypus; 1; };
        skip 'Run gate for Rust reference stream', 1 if !defined $stream;
        open my $fh, '<', $stream or croak $!;
        my @lines = <$fh>;
        close $fh or croak $!;
        like( $lines[-1], qr/\AEND\s\d+/xms, 'complete Rust reference stream' );
        my ( %seen, %errors );
        my $valid_fluid;

        for my $line (@lines) {
            chomp $line;
            my ( $tag, $precision, $k, $label, $input, $output, $status, $field ) = split /\t/xms,
                $line;
            next if $tag ne 'R' || !exists $names{$k};
            my $name = $names{$k} . ( $precision == 24 ? '_f32' : q{} );

            # Bound runtime while retaining multiple states and every error row.
            next if !$status && scalar( keys %{ $seen{$name} // {} } ) >= 8;

            $status = c_status( $k, $field, $status );
            my $sub = Math::RiceMath::Helmholtz->can($name);
            ok( $sub, "$name available" ) or next;
            my @args  = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $input;
            my $fluid = fluid( \@args );
            my $result;
            my $error = dies { $result = $sub->( $fluid, @args ); };

            if ($status) {
                check_error( $error, $status, $field, $name );
                $errors{$name}++;
                next;
            }
            is( $error, undef, "$name $label success" );
            next if $error;
            $valid_fluid //= $fluid;
            check_values( $precision, $k, $result, $output, "$name $label" );
            $seen{$name}{$input} = 1;
        }
        module_errors($valid_fluid);
        for my $base ( sort values %names ) {
            for my $suffix ( q{}, '_f32' ) {
                my $name = $base . $suffix;
                ok( scalar( keys %{ $seen{$name} // {} } ) >= 2, "$name two valid inputs" );
                next if $base =~ /\A(?:virial_b_dt|joule_thomson)/xms;
                ok( $errors{$name}, "$name error coverage" );
            }
        }
    }
    return;
}
replay( $ENV{RICEMATH_HELMHOLTZ_RESULTS} );
done_testing;
1;
