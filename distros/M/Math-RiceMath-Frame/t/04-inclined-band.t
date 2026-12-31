package main;
use 5.020;
use strict;
use warnings;
use autodie qw(open close);
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Test2::V0;
use Math::RiceMath::Frame;
require Replay;

plan( skip_all => 'repository results required' )
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' )
    && !length( $ENV{RICEMATH_FRAME_RESULTS} // q{} );

# The file holds the Rust results, as made by ada/tests/gen_inclined_band_vectors.rs.
my %rust;
open my $handle, '<', File::Spec->catfile( $Bin, 'inclined_band.tsv' );
while ( my $line = <$handle> ) {
    chomp $line;
    my ( $type, $name, $bits ) = split /\t/msx, $line;
    $rust{$type}{$name} = [ split /,/msx, $bits ];
}
close $handle;

sub frame_call {
    my ( $name, $type, @args ) = @_;
    my $full = $name . ( $type eq 'f32' ? '_f32' : q{} );
    return Math::RiceMath::Frame->can($full)->(@args);
}

sub same {
    my ( $type, $name, $got ) = @_;
    my @want = @{ $rust{$type}{$name} };
    my @bits = map { sprintf '%016s', Replay::bits( $_, $type ) } @{$got};
    is( \@bits, \@want, "$type $name has the Rust bits" );
    return;
}

sub values_of {
    my ( $type, $name ) = @_;
    return [ map { $type eq 'f32' ? unpack 'f>', pack 'H*', substr $_, 8 : Replay::number($_) }
            @{ $rust{$type}{$name} } ];
}

# Given the Rust inputs, when Perl calls both precisions, then every result has the Rust bits.
for my $type (qw(f64 f32)) {
    my $matrix = values_of( $type, 'matrix' );
    my $load   = values_of( $type, 'load' );
    my @axes   = ( 0.6, 0.8 );
    same( $type, 'rotation', frame_call( 'inclined_rotation', $type, @axes ) );
    my $held = frame_call( 'inclined_restrain', $type, $matrix, $load, 1, @axes );
    same( $type, 'restrain_k', $held->{k} );
    same( $type, 'restrain_f', $held->{f} );
    same( $type, 'restore',    frame_call( 'inclined_restore', $type, $load, 1, @axes ) );
    my $width = frame_call( 'half_bandwidth', $type, $matrix, 6 );
    is( $width, 2, "$type half bandwidth" );
    my $band = frame_call( 'band_from_dense', $type, $matrix, 6, $width );
    same( $type, 'band', $band );
    my $solved = frame_call( 'band_ldlt_solve', $type, $band, $width, $load );
    same( $type, 'factors',  $solved->{band} );
    same( $type, 'solution', $solved->{b} );

    # Given bad inputs, when called, then the C error is thrown.
    my $error = dies { frame_call( 'inclined_rotation', $type, 1, 1 ) };
    is( $error->field, 'cos', "$type bad axes name the field" );
    $error = dies { frame_call( 'inclined_restore', $type, $load, 2, @axes ) };
    is( $error->field, 'node', "$type bad node names the field" );
    $error = dies { frame_call( 'band_ldlt_solve', $type, [ 1, 0, 1, 1 ], 1, [ 1, 1 ] ) };
    isa_ok( $error, ['Math::RiceMath::Frame::Error::Unstable'], "$type mechanism" );
    like(
        dies { frame_call( 'half_bandwidth', $type, $matrix ) },
        qr/wrong[ ]argument[ ]count/msx,
        "$type argument count"
    );
}
done_testing;

1;
