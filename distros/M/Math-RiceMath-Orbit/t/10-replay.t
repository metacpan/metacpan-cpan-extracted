package main;
use 5.020;
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
require Test2::V0;
Test2::V0->import();
plan( skip_all => 'repository checkout required' )
    if !-e "$Bin/../../.git" && !$ENV{RICEMATH_ORBIT_RESULTS};
require Replay;

# Given no results variable, when the replay starts, then it names the missing variable.
{
    local $ENV{RICEMATH_ORBIT_RESULTS} = undef;
    like(
        dies( sub { Replay::read_replay() } ),
        qr/RICEMATH_ORBIT_RESULTS/xms,
        'missing results variable is fatal'
    );
}

# Given native rows, when every public sub runs, then status, bits and detail match.
my ( $rows,        $end )  = Replay::read_replay();
my ( $differences, %seen ) = (0);
for my $row ( @{$rows} ) {
    $seen{ $row->{precision} }{ $row->{name} }++;
    my $difference = Replay::compare_row($row);
    next              if !defined $difference;
    note($difference) if $differences < 10;
    $differences++;
}
note( scalar( @{$rows} ) . " replayed lines; $differences differences" );
is( $differences, 0, 'all native statuses, result bits and detail fields match' );

# Given the file, when counted, then END and coverage agree for both precisions.
is( scalar @{$rows}, $end, 'R count equals END' );
ok( $end > 0, 'reference contains rows' );
my @names = Replay::names();
for my $precision (qw(f64 f32)) {
    is( [ sort keys %{ $seen{$precision} // {} } ],
        [ sort @names ],
        "$precision covers every function"
    );
}

# Given a nested error, when its position changes, then the comparison detects it.
my ($nested) = grep { $_->{status} == 1 } @{$rows};
ok( defined $nested, 'reference includes a nested input error' );
if ($nested) {
    my %wrong = ( %{$nested}, status => 513 );
    ok( defined Replay::compare_row( \%wrong ), 'wrong error position is rejected' );
}
my %wrong_bits = ( %{ $rows->[0] }, outputs => '-' );
ok( defined Replay::compare_row( \%wrong_bits ), 'missing result bits are rejected' );
if ($nested) {
    my %wrong_field = ( %{$nested}, field => 'wrong_field' );
    ok( defined Replay::compare_row( \%wrong_field ), 'wrong detail field is rejected' );
}

# Given malformed transport, when decoded, then parsing fails before any public call.
for my $bad ( q{}, '0', 'not_hex', '0000000000000000,' ) {
    like(
        dies( sub { Replay::decode($bad) } ),
        qr/Invalid[ ]transport[ ]bits/xms,
        'malformed bits rejected'
    );
}
for my $bad ( "END 0", "R\tf16\t0\tcase\t-\t-\t0\t-", "R\tf64\t999\tcase\t-\t-\t0\t-" ) {
    ok( dies( sub { Replay::decode_line($bad) } ), 'malformed R row rejected' );
}
my %short = ( %{ $rows->[0] }, inputs => [] );
like(
    dies( sub { Replay::arguments( \%short ) } ),
    qr/Wrong[ ]flat[ ]argument[ ]count/xms,
    'short argument list rejected'
);

# Given f32 reference outputs, when narrowed, then the public result has identical bits.
my ($single) = grep {
           $_->{precision} eq 'f32'
        && $_->{name} eq 'true_from_eccentric'
        && $_->{status} == 0
        && $_->{outputs} ne $rows->[0]{outputs}
} @{$rows};
my $got = Math::RiceMath::Orbit::true_from_eccentric_f32( Replay::arguments($single) );
my ($want) = Replay::decode( $single->{outputs} );
is( Replay::bits( $got, 'f32' ), Replay::bits( $want, 'f32' ), 'native f32 result bits match' );

# Given independently generated O points, when both public precisions run, then each component meets the core bound.
{
    my ( $count, $failed, $total )
        = Replay::fresh_points("$Bin/../../tests/sverif/generated/fresh_points.tsv");
    is( $count,  $total, 'both precisions replay every fresh component' );
    is( $failed, 0,      'all fresh O bounds hold' );
}

# Given synthetic transport details, when fallback classes are constructed, then metadata survives later calls.
for my $kind ( 3, 4, 5, 6, 99 ) {
    my $detail = Math::RiceMath::Orbit::FFI::Detail->new;
    $detail->code( 512 + $kind );
    $detail->set(31);
    $detail->field('e');
    $detail->reason('synthetic transport failure');
    $detail->expected(4);
    $detail->found(3);
    $detail->index(2);
    $detail->expected_value(1.5);
    $detail->found_value(2.5);
    my $error = dies( sub { Math::RiceMath::Orbit::Error->throw($detail) } );
    my %class = ( 3 => 'NoConvergence', 4 => 'NullPointer', 5 => 'Panic', 6 => 'UnknownError' );
    isa_ok( $error, [ 'Math::RiceMath::Orbit::Error::' . ( $class{$kind} // 'UnknownError' ) ] );
    is( $error->status,   512 + $kind, 'full status' );
    is( $error->position, 1,           'logical argument position' );
    is( [ $error->expected, $error->found, $error->index ], [ 4, 3, 2 ],  'numeric metadata' );
    is( [ $error->expected_value, $error->found_value ],    [ 1.5, 2.5 ], 'value metadata' );
    $detail->field('changed');
    $detail->reason('changed');
    Math::RiceMath::Orbit::stumpff_c2(0);
    is( $error->field,  'e',                           'copied field' );
    is( $error->reason, 'synthetic transport failure', 'copied reason' );
}
done_testing();
1;
