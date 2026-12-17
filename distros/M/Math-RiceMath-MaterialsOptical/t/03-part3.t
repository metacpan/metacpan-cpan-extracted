package main;
use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use File::Spec;
use FindBin;
use lib File::Spec->catdir( $FindBin::Bin, File::Spec->updir, 'lib' );
use Math::RiceMath::MaterialsOptical;

# Expected bits come from one Rust core run on generated oracle rows, emitted by the gate.
my $results = $ENV{RICEMATH_MATERIALS_OPTICAL_RESULTS}
    || File::Spec->catfile( $FindBin::Bin, ( File::Spec->updir ) x 2,
    'target', 'perl', 'fixture_results.tsv' );
plan skip_all => "no results file: $results" if !-e $results;
my @NAMES = qw(nk_from_permittivity permittivity_from_nk absorption_coefficient
    photon_energy_ev wavelength_um extinction_coefficient wavenumber_per_cm
    wavelength_from_wavenumber_um frequency_thz wavelength_from_frequency_um
    drude tauc_lorentz lorentz drude_lorentz polynomial polynomial_derivatives
    sellmeier sellmeier2 sellmeier_derivatives formula4 formula4_derivatives
    evaluate material find refractive_index interpolate_nk kk_eps1);
my %HEAD = (
    formula4       => 1,
    lorentz        => 2,
    drude_lorentz  => 4,
    polynomial     => 2,
    sellmeier      => 2,
    sellmeier2     => 2,
    interpolate_nk => 1,
    kk_eps1        => 2
);
my $CLASS = 'Math::RiceMath::MaterialsOptical::Error';

sub _read {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my @lines = <$fh>;
    close $fh or croak "$path: $!";
    return @lines;
}

my %rows;
for my $line ( _read($results) ) {
    chomp $line;
    my ( $tag, $bits, $fn, undef, @data ) = split /\t/smx, $line;
    push @{ $rows{$fn}{$bits} }, \@data if $tag eq 'R' && $fn >= 19;
}

sub _doubles {
    my ($hex) = @_;
    $hex =~ s/,//smxg;
    return $hex eq q{-} ? () : unpack 'd>*', pack 'H*', $hex;
}

sub _bits { my (@v) = @_; return join q{,}, unpack '(H16)*', pack 'd>*', @v; }

sub _args {
    my ( $name, @a ) = @_;
    return ( { re => $a[0], im => $a[1] } ) if $name eq 'nk_from_permittivity';
    return ( pack 'C*', @a ) if $name eq 'find';
    return ( Math::RiceMath::MaterialsOptical::material( $a[0] ), $a[1] )
        if $name eq 'refractive_index';
    if ( $name eq 'evaluate' ) {
        my ( $formula, $lambda ) = splice @a, 0, 2;
        return ( $formula, [@a], $lambda );
    }
    $name =~ s/_derivatives\z//smx;
    return @a if !exists $HEAD{$name};
    my @head = splice @a, 0, $HEAD{$name};
    return ( @head, [@a] );
}

sub _flat {
    my ( $name, $r ) = @_;
    return (0)                    if !defined $r;
    return @{$r}                  if ref $r eq 'ARRAY';
    return ( $r->{re}, $r->{im} ) if ref $r eq 'HASH' && exists $r->{re};
    return (
        1, $r->{formula},
        @{ $r->{range_um} },
        scalar @{ $r->{coefficients} },
        @{ $r->{coefficients} },
        length $r->{name},
        unpack( 'C*', $r->{name} ),
        unpack( 'C*', $r->{references} )
    ) if ref $r eq 'HASH';
    return ($r);
}

sub _replay {
    for my $fn ( 0 .. $#NAMES ) {
        my $name = $NAMES[$fn];
        for my $width ( 64, 32 ) {
            my $sub    = $width == 32 ? "${name}_f32" : $name;
            my $source = ( $name eq 'material' || $name eq 'find' ) ? 'f64' : "f$width";
            my @good   = grep { $_->[2] == 0 } @{ $rows{ $fn + 19 }{$source} || [] };
            ok( @good >= 2, "$sub: two valid inputs" );
            my $call = Math::RiceMath::MaterialsOptical->can($sub);
            ok( $call, "$sub: exported binding" );
            next if !$call;
            for my $row ( @good[ 0 .. 1 ] ) {
                my $expected = $row->[1];

                # Compare f32 through pack f, preserving the core's rounded results.
                $expected = _bits( map { unpack 'f', pack 'f', $_ } _doubles($expected) )
                    if $width == 32 && $name ne 'material' && $name ne 'find';
                is( _bits( _flat( $name, $call->( _args( $name, _doubles( $row->[0] ) ) ) ) ),
                    $expected, "$sub: Rust bits" );
            }
        }
        next if !grep { $_ == $fn } ( 0, 10, 14, 16, 21, 24, 25 );
        my ($row) = grep { ( $_->[2] & 255 ) == 1 } @{ $rows{ $fn + 19 }{f64} };
        for my $suffix ( q{}, '_f32' ) {
            my $call = Math::RiceMath::MaterialsOptical->can( $name . $suffix );
            next if !$call;
            my $err = dies { $call->( _args( $name, _doubles( $row->[0] ) ) ) };
            isa_ok( $err, ["${CLASS}::InvalidInput"], "$name$suffix: error class" );
            is( [ map { $err->$_ } qw(status kind kind_name field position) ],
                [ $row->[2], 1, 'invalid_input', $row->[3], ( $row->[2] >> 8 ) - 1 ],
                "$name$suffix: C detail"
            );
            like( $err->reason, qr/\S/smx, "$name$suffix: reason present" );
            is( [ map { $err->$_ } qw(expected found index expected_value found_value) ],
                [ (undef) x 5 ],
                "$name$suffix: absent numeric detail"
            );
            like( "$err", qr/\Q@{[$err->reason]}\E/smx, "$name$suffix: reason in message" );
        }
    }

    return;
}
_replay();

# Given a missing record or a malformed slice, calls preserve absence or reject the shape.
for my $suffix ( q{}, '_f32' ) {
    my $lookup = Math::RiceMath::MaterialsOptical->can( 'material' . $suffix );
    my $find   = Math::RiceMath::MaterialsOptical->can( 'find' . $suffix );
    is( $lookup->(13),            undef, 'out-of-range material' );
    is( $find->("unknown\0name"), undef, 'length-delimited unknown material name' );
    my $poly = Math::RiceMath::MaterialsOptical->can( 'polynomial' . $suffix );
    like( dies { $poly->( 1, 1, [1] ) }, qr/need\srows\sof\s2/smx, 'partial row rejected' );
    my $f4 = Math::RiceMath::MaterialsOptical->can( 'formula4' . $suffix );
    like( dies { $f4->( 1, [] ) }, qr/need\srows\sof\s17/smx, 'short fixed array rejected' );
    my $sell = Math::RiceMath::MaterialsOptical->can( 'sellmeier' . $suffix );
    my $err  = dies { $sell->( 1, 0, [ 1, 1 ] ) };
    isa_ok( $err, ["${CLASS}::NoValue"], 'resonance error class' );
    is( [ $err->kind, $err->kind_name ], [ 2, 'no_value' ], 'resonance error detail' );
}
my $pm     = File::Spec->catfile( $FindBin::Bin, '../lib/Math/RiceMath/MaterialsOptical.pm' );
my $source = join q{}, _read($pm);
like( $source, qr/C<\Q$_\E>/smx, "POD for $_" ) for @Math::RiceMath::MaterialsOptical::EXPORT_OK;
done_testing;
1;
