#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Test2::V0;
use Math::RiceMath::Beams;
use FindBin qw($Bin);
use Carp    qw(croak);
use English qw(-no_match_vars);
my $path = "$Bin/../../tests/data/uncertain_reference.tsv";

if ( !-f $path || !eval { Math::RiceMath::Beams::FFI::find_library(); 1 } ) {
    plan( skip_all => 'uncertain reference replay requires repository and C library' );
}
open my $reference, '<', $path or croak "Cannot read reference: $OS_ERROR";
my @rows = <$reference>;
close $reference or croak "Cannot close reference: $OS_ERROR";
my $count = 0;
for my $line (@rows) {
    next if $line =~ /\A\#/xms;
    chomp $line;
    my ( $name, $vs, $us, $corr, $gs, $sigma ) = split /\t/xms, $line;
    next if $corr ne 'none';
    my @v      = split /,/xms, $vs;
    my @u      = split /,/xms, $us;
    my @g      = split /,/xms, $gs;
    my @inputs = map { { value => 0 + $v[$_], std_dev => 0 + $u[$_] } } 0 .. $#v;
    my ( $r, $plain );

    if ( $name =~ /\Ainfluence_/xms ) {
        my $call = Math::RiceMath::Beams->can($name);
        $r     = $call->(@inputs);
        $plain = $call->(@v);
    }
    else {
        my ( $kind, $method, $field ) = split /:/xms, $name;
        my %kinds = (
            simple_point          => 0,
            simple_uniform        => 1,
            simple_triangular     => 3,
            cantilever_point      => 6,
            cantilever_uniform    => 7,
            cantilever_end_couple => 8,
            cantilever_triangular => 10,
            fixed_uniform         => 12,
            propped_uniform       => 14
        );
        my $n        = $kind =~ /point\z/xms ? 3 : 2;
        my $call     = Math::RiceMath::Beams->can($method);
        my $measured = $call->(
            { kind => $kinds{$kind}, args => [ @inputs[ 0 .. $n - 1 ] ] },
            @inputs[ $n .. $#inputs ]
        );
        my $numeric
            = $call->( { kind => $kinds{$kind}, args => [ @v[ 0 .. $n - 1 ] ] }, @v[ $n .. $#v ] );
        $field .= '_value' if $method eq 'extremes' && $field !~ /_x\z/xms;
        $r     = $measured->{$field};
        $plain = $numeric->{$field};
    }
    is( pack( 'd', $r->{value} ), pack( 'd', $plain ), "$name nominal bits" );
    ok( abs( $r->{std_dev} - $sigma ) <= 1e-9 * $sigma, "$name std_dev" );

    my $floor = 0;
    if ( $name !~ /\Ainfluence_/xms ) {
        for my $g (@g) { $floor = abs($g) if abs($g) > $floor; }
        $floor *= 64 * 2.220446049250313e-16;
    }
    for my $k ( 0 .. $#g ) {
        ok( abs( $r->{gradient}[$k] - $g[$k] ) <= 1e-9 * abs( $g[$k] ) + $floor + 1e-45,
            "$name gradient $k" );
    }
    $count++;
}
ok( $count >= 30, 'reference rows replayed' );
for my $suffix ( '', '_f32' ) {
    my $call = Math::RiceMath::Beams->can( 'influence_reaction_a' . $suffix );
    is( $call->( 4, { value => 2, std_dev => 0 } )->{std_dev}, 0, 'exact input' );
    isnt( $call->( 4, { value => 2, std_dev => 0.01 } )->{gradient}[0],
        0, 'exact input keeps its full partial derivative' );
    like( dies { $call->( 4, { value => 2, std_dev => -1 } ) },
        qr/std_dev/xms, 'invalid deviation' );
    like( dies { $call->( 4, bless( { value => 2, std_dev => 0.1 }, 'Uncertain' ) ) },
        qr/correlation/xms, 'preserve correlations' );
    for my $deviation ( 'Inf', 'NaN' ) {
        like( dies { $call->( 4, { value => 2, std_dev => $deviation } ) },
            qr/std_dev/xms, 'nonfinite deviation' );
    }
    like( dies { $call->( { value => 4, std_dev => 0.1 } ) },
        qr/arguments/xms, 'short call is checked' );
    like( dies { $call->( -1, { value => 2, std_dev => 0.1 } ) },
        qr/span/xms, 'nominal range error' );
    like( dies { $call->( 4, { value => 2, std_dev => [] } ) },
        qr/std_dev/xms, 'std_dev must be numeric' );
    like( dies { $call->( 4, { value => [], std_dev => 0.1 } ) },
        qr/value/xms, 'value must be numeric' );
    like( dies { $call->( 4, { value => 2, std_dev => -1e-300 } ) },
        qr/std_dev/xms, 'negative deviation before float rounding' );
    my @warnings;
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    my $r = $call->( 4, { value => 0.1, std_dev => 0.1 } );
    like( $warnings[0], qr/near_limit:\sload_x/xms, 'warning names input' );
    ok( @{ $r->{warnings} }, 'warning returned' );
    my $moment = Math::RiceMath::Beams->can( 'influence_moment' . $suffix );
    $r = $moment->( 4, 2, { value => 2, std_dev => 0.01 } );
    like( $r->{warnings}[0], qr/load_x[ ]-[ ]section/xms, 'corner names the branch' );
    my $shear = Math::RiceMath::Beams->can( 'influence_shear' . $suffix );
    like( dies { $shear->( 4, 2, { value => 2, std_dev => 0.01 } ) },
        qr/jump/xms, 'scalar jump fails' );
}
done_testing;
