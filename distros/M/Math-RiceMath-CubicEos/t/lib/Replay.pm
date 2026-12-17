package Replay;

use strict;
use warnings;
use Carp                     qw( croak );
use English                  qw( -no_match_vars );
use Scalar::Util             qw( blessed );
use Math::RiceMath::CubicEos ();

# Numbered order is the fixture_results protocol. Integer positions refer to
# public arguments; nested mixture families and vector counts are decoded below.
my @TABLE = (
    [ 'omega_a',                   [0] ],
    [ 'omega_b',                   [0] ],
    [ 'm_factor',                  [0] ],
    [ 'alpha',                     [0] ],
    [ 'pure_a',                    [0] ],
    [ 'pure_da_dt',                [0] ],
    [ 'pure_b',                    [0] ],
    [ 'mixture_params',            [] ],
    [ 'mixture_d2a_dt2',           [] ],
    [ 'rachford_rice',             [] ],
    [ 'phase_compositions',        [] ],
    [ 'residual_enthalpy',         [] ],
    [ 'residual_entropy',          [] ],
    [ 'residual_gibbs',            [] ],
    [ 'z_roots',                   [0] ],
    [ 'z_phase',                   [ 0, 3 ] ],
    [ 'pressure',                  [] ],
    [ 'translated_volume',         [] ],
    [ 'ln_phi_shift',              [] ],
    [ 'wilson_k',                  [] ],
    [ 'wilson_ln_k',               [] ],
    [ 'wilson_pressure',           [] ],
    [ 'wilson_bubble_pressure',    [] ],
    [ 'wilson_dew_pressure',       [] ],
    [ 'wilson_bubble_temperature', [] ],
    [ 'wilson_dew_temperature',    [] ],
    [ 'wilson_vapor_fraction',     [] ],
    [ 'wilson_flash',              [] ],
    [ 'ln_phi',                    [] ],
    [ 'tangent_plane_distance',    [] ],
    [ 'stability_test',            [] ],
    [ 'saturation_pressure',       [0] ],
    [ 'saturation_z',              [0] ],
    [ 'saturation_temperature',    [0] ],
    [ 'bubble_pressure',           [] ],
    [ 'dew_pressure',              [] ],
    [ 'pt_flash',                  [] ],
);
my %FUNCTION;
for my $row (@TABLE) {
    my ($name) = @{$row};
    for my $type (qw( f64 f32 )) {
        my $public = $name . ( $type eq 'f32' ? '_f32' : q{} );
        $FUNCTION{$name}{$type} = Math::RiceMath::CubicEos->can($public)
            // croak "Missing public sub $public";
    }
}

# Logical argument positions in wasm/src/lib.rs PARAMS mapped to the C
# signatures in capi/src/lib.rs. Lengths count; omitted scratch buffers do not.
my %C_POSITION = (
    rachford_rice          => [ 0, 2 ],
    phase_compositions     => [ 0, 2, 4, 5, 6 ],
    translated_volume      => [ 0, 2, 4 ],
    tangent_plane_distance => [ 0, 1, 3, 5, 6,     undef ],
    stability_test         => [ 0, 1, 3, 4, undef, 5 ],
    ln_phi                 => [ 0, 1, 3, 4, 5,     undef, 6 ],
    pt_flash               => [ 0, 1, 3, 4, undef, 5,     6 ],
    wilson_vapor_fraction  => [ 0, 2, 4, 5, 6 ],
    wilson_flash           => [ 0, 2, 4, 5, 6, 7, 8 ],
);
$C_POSITION{$_} = [ 0, 1, 3, 4 ] for qw( mixture_params mixture_d2a_dt2 );
$C_POSITION{$_} = [ 0, 1, 3, 4, 5, undef ]
    for qw( residual_enthalpy residual_entropy residual_gibbs );
$C_POSITION{pressure} = [ 0, 1, 3, 4,     undef ];
$C_POSITION{$_}       = [ 0, 1, 3, undef, 4 ] for qw( bubble_pressure dew_pressure );
$C_POSITION{$_}       = [ 0, 2, 4 ] for qw(
    wilson_bubble_pressure wilson_dew_pressure wilson_bubble_temperature wilson_dew_temperature
);

sub c_status {
    my ( $name, $status ) = @_;
    return $status if $status < 256 || !exists $C_POSITION{$name};
    my $logical = int( $status / 256 ) - 1;
    my $c       = $C_POSITION{$name}[$logical] // croak "No C argument for $name position $logical";
    return ( $status % 256 ) + 256 * ( $c + 1 );
}

sub from_bits {
    my ($text) = @_;
    return                     if $text eq q{-};
    croak 'Invalid float bits' if $text !~ /\A[0-9a-f]{16}(?:,[0-9a-f]{16})*\z/xms;
    return map { unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H16', $_ } split /,/xms, $text;
}

sub to_bits {
    my @values = @_;
    return @values ? join q{,}, map { sprintf '%016x', unpack 'Q<', pack 'd<', $_ } @values : q{-};
}

sub round_f32 {
    my ($value) = @_;
    my $bits    = unpack 'L<', pack 'f<', $value;
    return unpack 'f<', pack 'L<', $bits;
}

sub component {
    my ( $tc, $pc, $omega ) = @_;
    return { tc => $tc, pc => $pc, omega => $omega };
}

sub arguments {
    my ( $name, @v )    = @_;
    my ( $n,    @args ) = (0);
    my %mixed = map { $_ => 1 } qw(
        mixture_params mixture_d2a_dt2 residual_enthalpy residual_entropy residual_gibbs
        pressure ln_phi tangent_plane_distance stability_test bubble_pressure dew_pressure pt_flash
        wilson_bubble_pressure wilson_dew_pressure wilson_bubble_temperature wilson_dew_temperature
        wilson_vapor_fraction wilson_flash
    );

    my %scalar = map { $_ => 1 } qw( wilson_k wilson_ln_k wilson_pressure );
    if ( $name =~ /\A(?:pure_|saturation_)/xms || $scalar{$name} ) {
        push @args, shift @v if $name !~ /\Awilson_/xms;
        push @args, component( splice @v, 0, 3 );
    }
    elsif ( $name =~ /\A(?:rachford_rice|phase_compositions|translated_volume)\z/xms ) {
        $n    = int shift @v;
        @args = ( [ splice @v, 0, $n ], [ splice @v, 0, $n ] );
    }
    elsif ( $mixed{$name} ) {
        my $family = $name =~ /\Awilson_/xms ? undef : int shift @v;
        $n = int shift @v;
        my @comps = map { component( splice @v, 0, 3 ) } 1 .. $n;
        my $first = \@comps;
        if ( defined $family ) {
            my @kij = splice @v, 0, int shift @v;
            $first = { family => $family, comps => \@comps, kij => @kij ? \@kij : undef };
        }
        @args = ( $first, [ splice @v, 0, $n ] );
        push @args, [ splice @v, 0, $n ] if $name eq 'tangent_plane_distance';
    }
    push @args, @v;
    my %work = map { $_ => 1 } qw(
        mixture_params mixture_d2a_dt2 residual_enthalpy residual_entropy residual_gibbs
        pressure ln_phi tangent_plane_distance stability_test bubble_pressure dew_pressure pt_flash
    );
    my %output = map { $_ => 1 }
        qw( ln_phi stability_test bubble_pressure dew_pressure wilson_vapor_fraction );
    push @args, [ (0) x ( 6 * $n ) ] if $work{$name};
    push @args, [ (0) x $n ]         if $output{$name};
    push @args, [ (0) x $n ], [ (0) x $n ]
        if $name eq 'pt_flash' || $name eq 'phase_compositions';
    push @args, [ (0) x $n ], [ (0) x $n ], [ (0) x $n ] if $name eq 'wilson_flash';
    return @args;
}

sub results {
    my ( $name, $result, @args ) = @_;
    return @{ $args[-2] }, @{ $args[-1] } if $name eq 'phase_compositions';
    return @{$result}{qw( a b da_dt )} if $name eq 'mixture_params';
    return ( $result->{count}, @{ $result->{z} }, (0) x ( 3 - $result->{count} ) )
        if $name eq 'z_roots';
    return @{$result} if $name eq 'ln_phi' || $name eq 'saturation_z';
    return ( @{$result}{qw( phase v z_liquid z_vapor iterations )}, @{ $args[-2] }, @{ $args[-1] } )
        if $name eq 'pt_flash';
    return ( $result, @{ $args[-2] }, @{ $args[-1] } ) if $name eq 'wilson_flash';
    return ( $result, @{ $args[-1] } )
        if $name =~ /\A(?:stability_test|bubble_pressure|dew_pressure)\z/xms;
    return $result;
}

sub compare_row {
    my ( $report, $line ) = @_;
    my @fields = split /\t/xms, $line, -1;
    croak 'Expected eight R fields' if @fields != 8;
    my ( $tag, $type, $number, $label, $input, $want, $status, $field ) = @fields;
    croak 'Invalid R row'
        if $tag ne 'R'
        || $type   !~ /\Af(?:32|64)\z/xms
        || $number !~ /\A\d+\z/xms
        || $number >= @TABLE
        || $status !~ /\A\d+\z/xms;
    my ( $name, $integers ) = @{ $TABLE[$number] };
    my @values = from_bits($input);
    @values = map { round_f32($_) } @values if $type eq 'f32';
    my @args = arguments( $name, @values );
    $args[$_] = int $args[$_] for @{$integers};
    my $expected = c_status( $name, $status );
    $report->{translated} += $expected != $status;
    my ( $code, $kind, $detail, @out ) = ( 0, 0, q{-} );
    my $ok = eval {
        my $result = $FUNCTION{$name}{$type}->(@args);
        @out = results( $name, $result, @args );
        1;
    };
    if ( !$ok ) {
        my $error = $EVAL_ERROR;
        croak $error if !blessed($error) || !$error->isa('Math::RiceMath::CubicEos::Error');
        $code   = $error->status;
        $kind   = $error->kind;
        $detail = $error->field || q{-};
    }
    my $bits = to_bits(@out);
    if ( $code != $expected || $kind != $status % 256 || $bits ne $want || $detail ne $field ) {
        $report->{mismatches}++;
        push @{ $report->{differences} },
              "$label $type $name: expected $expected/$want/$field (kind "
            . ( $status % 256 )
            . "), got $code/$bits/$detail (kind $kind)"
            if @{ $report->{differences} } < 10;
    }
    my $public = $name . ( $type eq 'f32' ? '_f32' : q{} );
    $report->{seen}{$public}++;
    $report->{count}++;
    $report->{errors}++ if $status;
    return;
}

sub replay {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot read $path: $OS_ERROR";
    my @lines = <$fh>;
    close $fh or croak "Cannot close $path: $OS_ERROR";
    my $report = {
        count       => 0,
        errors      => 0,
        translated  => 0,
        mismatches  => 0,
        differences => [],
        seen        => {}
    };
    for my $line (@lines) {
        chomp $line;
        croak 'Row after END' if defined $report->{end};
        if ( $line =~ /\AEND\s(\d+)\z/xms ) {
            $report->{end} = 0 + $1;
        }
        else {
            compare_row( $report, $line );
        }
    }
    croak 'Missing END' if !defined $report->{end};
    return $report;
}

1;

__END__

=head1 NAME

Replay - Test-only replay of the Rust fixture results through the public Perl API

=head1 DESCRIPTION

C<replay($path)> checks every numbered row and returns counts, public function
coverage, and the first ten differences. Both precisions use the protocol's
widened f64 output bits. C<from_bits>, C<to_bits>, and C<round_f32> provide the
little-endian bit conversions used by the replay.

=cut
