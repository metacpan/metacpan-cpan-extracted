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
use Math::RiceMath::GraphInvariants;
use Math::RiceMath::GraphInvariants::Chromatic ();
use Math::RiceMath::GraphInvariants::Families  ();
my $G     = 'Math::RiceMath::GraphInvariants::Graph';
my @names = (
    @Math::RiceMath::GraphInvariants::Chromatic::EXPORT_OK,
    @Math::RiceMath::GraphInvariants::Families::EXPORT_OK
);
my %wanted = map  { $_ => 1 } @names;
my @rows   = grep { $wanted{ $_->{function} } } @{ Fixture::read_table('exact.tsv') };

sub additional_rows {
    my ($file) = @_;
    open my $fh, '<', File::Spec->catfile( $RealBin, 'fixtures', $file ) or croak "open: $!";
    my @lines = grep { !/\A\#/xms } <$fh>;
    close $fh or croak "close: $!";
    chomp @lines;
    my @extra;
    for my $line (@lines) {
        my %row;
        @row{qw(function case graph ints error o x)} = split /\t/xms, $line;
        $row{$_} = undef for grep { $row{$_} eq q{-} } keys %row;
        push @extra, \%row;
    }
    return @extra;
}

push @rows, additional_rows($_) for qw(chromatic_more.tsv families_more.tsv families_euler.tsv);

sub run_row {
    my ($row) = @_;
    my $fn = Math::RiceMath::GraphInvariants->can( $row->{function} )
        // Math::RiceMath::GraphInvariants::Chromatic->can( $row->{function} )
        // Math::RiceMath::GraphInvariants::Families->can( $row->{function} );
    my @arg = defined $row->{graph} ? ( Fixture::graph( $row->{graph} =~ s/:-\z/:/rxms ) ) : ();
    push @arg, $row->{ints} if defined $row->{ints};
    return $fn->(@arg);
}

sub texts {
    my ($got) = @_;
    return [ map {"$_"} @{ $got->coefficients } ] if ref $got && $got->can('coefficients');
    return ["$got"];
}

# Given each fixture row, when its function runs, then the exact value or the error class agrees.
for my $row (@rows) {
    my ( $got, $err );
    eval { $got = run_row($row); 1; } or $err = $@;
    my $label = "$row->{function} $row->{case}";
    if ( defined $row->{error} ) {
        ok( Fixture::error_ok( $row->{error}, $err ), "$label error" );
        next;
    }
    ok( !$err, "$label succeeds" ) or next;
    if ( $row->{function} eq 'line_graph' ) {
        ok( $got->equals( Fixture::graph( $row->{o} ) ), "$label O" );
        next;
    }
    for my $col (qw(o x)) {
        next if !defined $row->{$col};
        ( my $want = $row->{$col} ) =~ tr/,/;/;
        is( texts($got), Fixture::exact($want), "$label $col" );
    }
}
is( scalar @rows, 556, 'fixture rows replayed' );

# Given an edge input of the Rust unit tests, when each function runs, then the Rust value results.
my %edge = (
    chromatic_number                => [ [ $G->empty(0) ],    0 ],
    acyclic_orientation_count       => [ [ $G->complete(3) ], 6 ],
    proper_colouring_count          => [ [ $G->path(3), 3 ],  12 ],
    chromatic_index                 => [ [ $G->cycle(5) ],    3 ],
    labeled_graph_count             => [ [0],                 1 ],
    connected_labeled_graph_count   => [ [0],                 1 ],
    labeled_tree_count              => [ [1],                 1 ],
    unlabeled_graph_count           => [ [4],                 11 ],
    unlabeled_tree_count            => [ [2],                 1 ],
    labeled_rooted_tree_count       => [ [0],                 0 ],
    labeled_forest_count            => [ [0],                 1 ],
    unlabeled_rooted_tree_count     => [ [4],                 4 ],
    unlabeled_connected_graph_count => [ [4],                 6 ],
    unlabeled_forest_count          => [ [0],                 1 ],
    labeled_even_graph_count        => [ [0],                 1 ],
    labeled_bicoloured_graph_count  => [ [2],                 6 ],
);
for my $name ( sort keys %edge ) {
    my ( $arg, $want ) = @{ $edge{$name} };
    my $fn = Math::RiceMath::GraphInvariants->can($name);
    is( texts( $fn->( @{$arg} ) ), [$want], "$name edge" );
}
is( Math::RiceMath::GraphInvariants::Chromatic::chromatic_polynomial( $G->complete(3) )
        ->coefficients,
    [ 0, 2, -3, 1 ],
    'chromatic_polynomial K3'
);
ok( Math::RiceMath::GraphInvariants::Chromatic::line_graph( $G->path(3) )->equals( $G->path(2) ),
    'line_graph P3' );
done_testing();
1;
