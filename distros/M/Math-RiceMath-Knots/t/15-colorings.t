package main;

use strict;
use warnings;

use Test2::V0;
use FindBin ();
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";
use Fixture;
use Math::BigInt;
use Math::RiceMath::Knots ();

my $Pd = 'Math::RiceMath::Knots::Pd::PdCode';
my $Co = 'Math::RiceMath::Knots::Colorings';

sub pd_of {
    my ($row) = @_;
    return $Pd->new( Fixture::crossings( $row->{pd} ) );
}

my %RUN = (
    fox_coloring_count => sub { $Co->can('fox_coloring_count')->( pd_of( $_[0] ), $_[0]{ints} ) },
    is_tricolorable    => sub { $Co->can('is_tricolorable')->( pd_of( $_[0] ) ) },
    fox_coloring_count_mod =>
        sub { $Co->can('fox_coloring_count_mod')->( pd_of( $_[0] ), $_[0]{ints} ) },
    is_fox_colorable => sub { $Co->can('is_fox_colorable')->( pd_of( $_[0] ), $_[0]{ints} ) },
);

sub replay {
    my ($file) = @_;
    my $rows = [
        $file =~ m{\Aexact}xms ? Fixture::read_bundled($file) : Fixture::read_repo_file($file) ];
    my $n = 0;
    for my $row ( grep { exists $RUN{ $_->{function} } } @{$rows} ) {
        my $got   = eval { $RUN{ $row->{function} }->($row) };
        my $err   = defined $got ? undef : $@;
        my $label = join q{ }, $row->{function}, $row->{case}, ( $row->{ints} // q{-} );
        if ( defined $row->{error} ) {
            ok( Fixture::error_ok( $row->{error}, $err ), $label ) or diag("got $err");
        }
        else {
            ok( defined $got && Math::BigInt->new($got) == Math::BigInt->new( $row->{o} ), $label )
                or diag("got @{[$err // '']}");
        }
        $n++;
    }
    return $n;
}

my $replayed = replay('exact.tsv') + replay('tests/data/coloring_mod.tsv');
ok( $replayed >= Fixture::checkout_only( 680, 470 ), "replayed $replayed fixture rows" );

subtest 'edge inputs' => sub {
    my $trefoil = $Pd->new( [ [ 4, 2, 5, 1 ], [ 2, 6, 3, 5 ], [ 6, 4, 1, 3 ] ] );
    my $unknot  = $Pd->unknot;
    is( $Co->can('fox_coloring_count')->( $trefoil, 3 ), 9, 'trefoil 3-colorings' );
    is( $Co->can('fox_coloring_count')->( $unknot,  5 ), 5, 'unknot 5-colorings' );
    ok( $Co->can('is_tricolorable')->($trefoil), 'trefoil is tricolorable' );
    ok( !$Co->can('is_tricolorable')->($unknot), 'unknot is not' );
    is( $Co->can('fox_coloring_count_mod')->( $unknot, 12 ), 12, 'unknot mod 12' );
    ok( $Co->can('is_fox_colorable')->( $trefoil, 6 ),  'trefoil colorable mod 6' );
    ok( !$Co->can('is_fox_colorable')->( $unknot, 12 ), 'unknot not colorable' );

    for my $p ( 0, 1, 4, 65_537 ) {
        my $e = eval { $Co->can('fox_coloring_count')->( $trefoil, $p ); 1 } ? undef : $@;
        is( $e->name, 'p', "refused p $p" );
    }
    my $e = eval { $Co->can('is_fox_colorable')->( $trefoil, 65_536 ); 1 } ? undef : $@;
    is( $e->name, 'n', 'refused n' );
};

done_testing;

1;
