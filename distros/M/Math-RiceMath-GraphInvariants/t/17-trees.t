package main;
use strict;
use warnings;

BEGIN {
    if ( eval { require Test2::V0; 1; } ) {
        Test2::V0->import;
    }
    else { require Test::More; Test::More::plan( skip_all => 'Test2::V0 is not installed' ); }
}
use Carp qw(croak);
use File::Spec;
use FindBin qw($RealBin);
use lib "$RealBin/lib";
use Fixture;
use Math::RiceMath::GraphInvariants qw(
    spanning_tree_count tutte_polynomial flow_polynomial reliability_polynomial
);
my $G      = 'Math::RiceMath::GraphInvariants::Graph';
my %wanted = map { $_ => 1 } qw(
    spanning_tree_count tutte_polynomial flow_polynomial reliability_polynomial
);
my @rows;

for my $file (qw(exact.tsv values.tsv values_f32.tsv)) {
    push @rows, grep { $wanted{ $_->{function} } } @{ Fixture::read_table($file) };
}
open my $fh, '<', File::Spec->catfile( $RealBin, 'fixtures', 'tutte_more.tsv' ) or croak "open: $!";
while ( my $line = <$fh> ) {
    next if $line =~ /\A\#/xms;
    chomp $line;
    my %row;
    @row{qw(function case graph ints error o x)} = split /\t/xms, $line;
    $row{$_} = undef for grep { $row{$_} eq q{-} } keys %row;
    push @rows, \%row;
}
close $fh or croak "close: $!";

sub text {
    my ($got) = @_;
    return join q{;}, @{ $got->coefficients } if ref $got && $got->can('coefficients');
    if ( ref $got && $got->can('x_degree') ) {
        my @c;
        for my $i ( 0 .. $got->x_degree ) {
            push @c, map { $got->coefficient( $i, $_ ) } 0 .. $got->y_degree;
        }
        return join q{;}, $got->x_degree, $got->y_degree, @c;
    }
    return "$got";
}

# Given a fixture, when its export runs, then both independent values or the error class agree.
my %counts;
for my $row (@rows) {
    my $fn = Math::RiceMath::GraphInvariants->can( $row->{function} );
    my ( $got, $err );
    eval { $got = $fn->( Fixture::graph( $row->{graph} =~ s/:-\z/:/rxms ) ); 1; } or $err = $@;
    my $label = "$row->{function} $row->{case}";
    $counts{ $row->{function} }++;
    if ( defined $row->{error} ) {
        ok( Fixture::error_ok( $row->{error}, $err ), "$label error" );
        next;
    }
    ok( !$err, "$label succeeds" ) or next;
    for my $col (qw(o x)) {
        next if !defined $row->{$col};
        ( my $want = $row->{$col} ) =~ tr/,/;/;
        is( text($got), $want, "$label $col" );
    }
}
is( \%counts,
    {   spanning_tree_count    => 51,
        tutte_polynomial       => 35,
        flow_polynomial        => 17,
        reliability_polynomial => 17
    },
    '120 fixture rows replayed'
);

# Given Rust edge inputs, when each export runs, then its boundary convention agrees.
is( "" . spanning_tree_count( $G->empty(0) ),       '0',     'empty tree count' );
is( text( tutte_polynomial( $G->empty(3) ) ),       '0;0;1', 'edgeless Tutte' );
is( text( flow_polynomial( $G->path(25) ) ),        '0',     'bridge flow at edge limit' );
is( text( reliability_polynomial( $G->empty(0) ) ), '1',     'empty reliability' );
for my $name (qw(tutte_polynomial flow_polynomial reliability_polynomial)) {
    my $fn  = Math::RiceMath::GraphInvariants->can($name);
    my $err = dies { $fn->( $G->complete(8) ) };
    ok( Fixture::error_ok( 'InvalidInput:g', $err ), "$name edge limit" );
}

# Given a connected graph, when T is evaluated at (1,1), then it equals its tree count.
for my $g ( $G->path(25), $G->cycle(24), $G->complete(5), $G->petersen ) {
    is( "" . tutte_polynomial($g)->evaluate( 1, 1 ), "" . spanning_tree_count($g), 'T(1,1)' );
    my $subsets = 2**$g->size;
    is( "" . tutte_polynomial($g)->evaluate( 2, 2 ), "$subsets", 'T(2,2)' );
}

# Given the Rust butterfly graph, when trees are counted, then the two cycles contribute 3*3.
my $butterfly = $G->from_edges( 5, [ [ 0, 1 ], [ 1, 2 ], [ 2, 0 ], [ 2, 3 ], [ 3, 4 ], [ 4, 2 ] ] );
my $product   = 3 * 3;
is( "" . spanning_tree_count($butterfly), "$product", 'butterfly tree count' );
done_testing();
1;
