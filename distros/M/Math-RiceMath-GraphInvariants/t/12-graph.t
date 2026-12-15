package main;

use strict;
use warnings;

BEGIN {
    if ( eval { require Test2::V0; 1; } ) {
        Test2::V0->import;
    }
    else {
        require Test::More;
        Test::More::plan( skip_all => 'Test2::V0 is not installed' );
    }
}
use FindBin qw($RealBin);
use lib "$RealBin/lib";
use Fixture;
use Math::RiceMath::GraphInvariants;

my $G       = 'Math::RiceMath::GraphInvariants::Graph';
my $ERR     = 'Math::RiceMath::GraphInvariants::Error';
my $INVALID = "${ERR}::InvalidInput";
my $NOVALUE = "${ERR}::NoValue";

sub edge_list {
    my ($g) = @_;
    my ( $it, @edge ) = ( $g->edges );
    while ( my $e = $it->next_edge ) { push @edge, "$e->[0]-$e->[1]"; }
    return \@edge;
}

sub invalid_name {
    my ($code) = @_;
    my $err = dies { $code->() };
    return ref $err && $err->isa($INVALID) ? $err->name : 'no error';
}

# Given the error classes, the text equals the Rust Display text.
my $bad = dies { $INVALID->throw( name => 'g', reason => 'x' ) };
is( "$bad",                                   'invalid input g: x',         'InvalidInput text' );
is( [ $bad->kind, $bad->name, $bad->reason ], [ 'InvalidInput', 'g', 'x' ], 'InvalidInput fields' );
isa_ok( $bad, [$ERR], 'InvalidInput is an Error' );
my $none = dies { $NOVALUE->throw( reason => 'r' ) };
is( "$none",                        'no value: r',      'NoValue text' );
is( [ $none->kind, $none->reason ], [ 'NoValue', 'r' ], 'NoValue fields' );
like(
    dies { $NOVALUE->overflow },
    qr/does[ ]not[ ]fit[ ]the[ ]integer[ ]type/xms,
    'overflow is NoValue'
);

# Given the fixture files, the reader gives every row and the checks follow common/mod.rs.
my %count = ( 'exact.tsv' => 903, 'values.tsv' => 212, 'values_f32.tsv' => 212 );
my $rows  = 0;
for my $file ( sort keys %count ) {
    my $table = Fixture::read_table($file);
    is( scalar @{$table}, $count{$file}, "$file has $count{$file} rows" );
    for my $row ( @{$table} ) {
        my $g     = Fixture::graph( $row->{graph} // q{-} );
        my $field = $row->{graph} // q{-};
        my ( undef, $list ) = split /:/xms, $field, 2;
        my $want = defined $list ? join q{,}, grep {length} split /,/xms, $list : q{};
        my $got  = join q{,}, @{ edge_list($g) };
        if ( $got ne $want || $g->size != scalar @{ edge_list($g) } ) {
            fail("$file $row->{function} $row->{case}: graph $field gives edges $got");
        }
        $rows++;
    }
}
is( $rows, 1327, 'every graph of every fixture row builds and lists its edges back' );
ok( Fixture::num('inf') > 1e308 && Fixture::num('-inf') < -1e308, 'inf parses' );
ok( Fixture::num('nan') != Fixture::num('nan'),                   'nan parses' );
ok( !Fixture::within( Fixture::num('nan'), 1 ),          'a NaN error is outside every bound' );
ok( Fixture::within( 1, 1 ) && !Fixture::within( 2, 1 ), 'within is err <= bound' );
ok( Fixture::eps('f32') > Fixture::eps('f64'),           'eps of f32 is larger' );
is( Fixture::max_diff( [ 1, 2 ], [ 1, 4 ] ), 2,                   'max_diff' );
is( Fixture::max_diff( [1],      [ 1, 2 ] ), Fixture::num('inf'), 'max_diff, other lengths' );
ok( Fixture::close_to( 1.0,  1.0 + Fixture::eps('f64'), 1, 'f64' ), 'close_to inside the bound' );
ok( !Fixture::close_to( 1.0, 1.0 + 4 * Fixture::eps('f64'), 1, 'f64' ),
    'close_to outside the bound' );
ok( Fixture::error_ok( 'NoValue', $none ) && !Fixture::error_ok( 'NoValue', $bad ),
    'error_ok NoValue' );
ok( Fixture::error_ok( 'InvalidInput:g', $bad ) && !Fixture::error_ok( 'InvalidInput:h', $bad ),
    'error_ok InvalidInput' );
is( Fixture::exact('-4;170141183460469231731687303715884105727'),
    [ '-4', '170141183460469231731687303715884105727' ],
    'exact keeps every digit'
);

# Given the bit helpers, they give the Rust values (unit test bits).
is( [   Math::RiceMath::GraphInvariants::Graph::low_bits(0),
        Math::RiceMath::GraphInvariants::Graph::low_bits(3),
        Math::RiceMath::GraphInvariants::Graph::low_bits(32)
    ],
    [ 0, 7, 0xFFFF_FFFF ],
    'low_bits'
);
is( [   Math::RiceMath::GraphInvariants::Graph::bit(31),
        Math::RiceMath::GraphInvariants::Graph::bit(32)
    ],
    [ 2**31, 0 ],
    'bit'
);
is( [   Math::RiceMath::GraphInvariants::Graph::lowest(8),
        Math::RiceMath::GraphInvariants::Graph::lowest(0)
    ],
    [ 3, 32 ],
    'lowest'
);

# Given a bad input, the constructors throw InvalidInput with the Rust argument name.
ok( lives { $G->empty(32) }, 'empty(32) is valid' );
is( invalid_name( sub { $G->empty(33) } ), 'n', 'empty(33)' );
for my $edges ( [ [ 0, 3 ] ], [ [ 1, 1 ] ], [ [ 0, 1 ], [ 1, 0 ] ] ) {
    is( invalid_name( sub { $G->from_edges( 3, $edges ) } ),
        'edges', 'from_edges rejects a bad edge list' );
}
is( invalid_name( sub { $G->cycle(2) } ),                     'n', 'cycle(2)' );
is( invalid_name( sub { $G->star(0) } ),                      'n', 'star(0)' );
is( invalid_name( sub { $G->wheel(3) } ),                     'n', 'wheel(3)' );
is( invalid_name( sub { $G->hypercube(6) } ),                 'd', 'hypercube(6)' );
is( invalid_name( sub { $G->grid( 5, 7 ) } ),                 'r', 'grid(5, 7)' );
is( invalid_name( sub { $G->complete_bipartite( 20, 13 ) } ), 'a', 'complete_bipartite(20, 13)' );

# Given the families, order and size equal the Rust values and the edges are simple.
my @family = (
    [ $G->path(6),                    6,  5 ],
    [ $G->cycle(5),                   5,  5 ],
    [ $G->complete(32),               32, 496 ],
    [ $G->complete_bipartite( 3, 4 ), 7,  12 ],
    [ $G->star(6),                    6,  5 ],
    [ $G->wheel(6),                   6,  10 ],
    [ $G->hypercube(5),               32, 80 ],
    [ $G->grid( 3, 4 ),               12, 17 ],
    [ $G->petersen,                   10, 15 ],
    [ $G->path(0),                    0,  0 ],
);
for my $f (@family) {
    my ( $g, $n, $m ) = @{$f};
    is( [ $g->order, $g->size, scalar @{ edge_list($g) } ],
        [ $n,        $m,       $m ],
        "family of $n vertices, $m edges"
    );
}
ok( ( grep { $G->petersen->degree($_) != 3 } 0 .. 9 ) == 0, 'Petersen is 3-regular' );
ok( $G->cycle(4)->has_edge( 0, 3 ) && $G->wheel(5)->has_edge( 1, 4 ),
    'cycle and wheel closing edges' );

# Given edits, they give the Rust graphs; a bad label changes nothing.
my $p4 = $G->path(4);
is( $p4->without_edge( 1, 2 )->size, 2, 'without_edge' );
ok( $p4->with_edge( 0, 3 )->equals( $G->cycle(4) ),               'with_edge' );
ok( $p4->without_vertex(0)->equals( $G->path(3) ),                'without_vertex' );
ok( $p4->without_vertex(9)->equals($p4),                          'without_vertex out of range' );
ok( $G->cycle(4)->contract( 0, 1 )->equals( $G->complete(3) ),    'contract' );
ok( $G->complete(4)->contract( 3, 2 )->equals( $G->complete(3) ), 'contract, reversed labels' );
ok( $G->complete(32)->without_vertex(31)->equals( $G->complete(31) ), 'without_vertex 31 of 32' );
ok( $G->complete(32)->without_vertex(0)->equals( $G->complete(31) ),  'without_vertex 0 of 32' );
my $path3 = $G->path(3);

for my $uv ( [ 1, 1 ], [ 3, 1 ], [ 1, 3 ], [ 3, 3 ], [ 18446744073709551615, 0 ] ) {
    ok( $path3->with_edge( @{$uv} )->equals($path3), "with_edge(@{$uv}) changes nothing" );
}
ok( $path3->with_edge( 0, 2 )->equals( $G->complete(3) ), 'with_edge adds a missing edge' );
my $c4 = $G->cycle(4);
for my $uv ( [ 0, 0 ], [ 2, 2 ], [ 0, 4 ], [ 4, 0 ], [ 4, 4 ] ) {
    ok( $c4->contract( @{$uv} )->equals($c4), "contract(@{$uv}) changes nothing" );
}
ok( $G->complete(3)->contract( 1, 0 )->equals( $G->path(2) ), 'contract keeps shared neighbors' );
ok( $G->wheel(4)->equals( $G->complete(4) ),                  'smallest wheel is K4' );

# Given complement and accessors, they give the Rust values.
my $g2 = $G->from_edges( 4, [ [ 0, 1 ], [ 2, 3 ] ] );
ok( $g2->complement->size == 4 && $g2->complement->complement->equals($g2), 'complement' );
is( [ $g2->vertex_set, $g2->neighbors(40), $g2->degree(40), $g2->has_edge( 0, 40 ) ? 1 : 0 ],
    [ 15,              0,                  0,               0 ],
    'accessors out of range'
);
is( edge_list( $G->complete(3) ), [ '0-1', '0-2', '1-2' ], 'edges of K3' );
my $done = $G->complete(3)->edges;
$done->next_edge for 1 .. 3;
is( [ $done->next_edge, $done->next_edge ], [], 'the iterator stays finished' );
is( $G->complete(32)->complement->size,     0,  'complement of K32' );

done_testing();

1;
