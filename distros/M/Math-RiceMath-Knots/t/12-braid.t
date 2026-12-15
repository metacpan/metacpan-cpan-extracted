package main;

use strict;
use warnings;

use Test2::V0;
use File::Spec ();
use FindBin    ();
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";
use Fixture;
use Math::RiceMath::Knots::Braid;
use Math::RiceMath::Knots::Pd;

my $Pd      = 'Math::RiceMath::Knots::Pd::PdCode';
my $Roles   = 'Math::RiceMath::Knots::Pd::Roles';
my $Br      = 'Math::RiceMath::Knots::Braid';
my @TREFOIL = ( [ 4, 2, 5, 1 ], [ 2, 6, 3, 5 ], [ 6, 4, 1, 3 ] );

sub caught {
    my ($code) = @_;
    eval { $code->(); 1 } and return;
    return $@;
}

# Replay of the fixture rows that run the PdCode constructor and component_count.
my $rows     = Fixture::read_file( File::Spec->catfile( $FindBin::Bin, 'fixtures', 'exact.tsv' ) );
my $replayed = 0;
for my $row ( grep { $_->{function} eq 'component_count' } @{$rows} ) {
    my $got   = eval { [ $Pd->new( Fixture::crossings( $row->{pd} ) )->component_count ] };
    my $err   = $got ? undef : $@;
    my $label = "component_count $row->{case}";
    if ( defined $row->{error} ) {
        ok( Fixture::error_ok( $row->{error}, $err ), $label ) or diag("got $err");
    }
    else {
        ok( $got && Fixture::exact_ok( $got, $row->{o} ), $label ) or diag("got @{[$err // '']}");
    }
    $replayed++;
}
ok( $replayed > 0, "replayed $replayed fixture rows" );

subtest 'Error classes' => sub {
    my $e = caught( sub { Math::RiceMath::Knots::Error::InvalidInput->throw( 'pd', 'x' ) } );
    is( "$e",                   'invalid input pd: x',    'display of InvalidInput' );
    is( [ $e->kind, $e->name ], [ 'InvalidInput', 'pd' ], 'fields' );
    $e = caught( sub { Math::RiceMath::Knots::Error::NoValue->throw('r') } );
    is( "$e", 'no value: r', 'display of NoValue' );
};

subtest 'BraidWord' => sub {
    my $w = $Br->new( 3, [ 1, -2, 2 ] );
    is( [ $w->strands, $w->len, $w->is_empty ], [  3, 3,  0 ], 'accessors' );
    is( $w->inverse->letters,                   [ -2, 2, -1 ], 'inverse' );
    ok( $Br->new( 4, [] )->is_empty, 'empty word' );
    my $name = sub {
        my @arg = @_;
        my $e   = caught( sub { $Br->new(@arg) } );
        return $e ? $e->name : q{};
    };
    is( $name->( 1,  [] ),           'strands', 'one strand' );
    is( $name->( 17, [1] ),          'strands', 'seventeen strands' );
    is( $name->( 3,  [0] ),          'letters', 'zero letter' );
    is( $name->( 3,  [-3] ),         'letters', 'letter too large' );
    is( $name->( 3,  [ (1) x 65 ] ), 'letters', 'too many letters' );
};

subtest 'PdCode trefoil' => sub {
    my $pd = $Pd->new( \@TREFOIL );
    is( [ $pd->crossing_count, $pd->component_count ], [ 3, 1 ], 'counts' );
    my $sum = 0;
    $sum += $pd->sign($_) for 0 .. 2;
    is( $sum, 3, 'writhe' );
    is( [ $pd->next_edge(6), $pd->next_edge(2), $pd->component_of(6), scalar $pd->component_of(7) ],
        [ 1,                 3,                 0,                    undef ],
        'edge walks'
    );
    my $r = $pd->roles(0);
    is( $r->tuple,                                $TREFOIL[0], 'roles tuple' );
    is( $r->switched->switched,                   $r,          'switched twice' );
    is( $Pd->from_oriented( [] )->crossing_count, 0,           'no roles' );
};

subtest 'PdCode edits' => sub {
    my $pd = $Pd->new( \@TREFOIL );
    my $sw = $pd->switched(1);
    is( $sw->sign(1),     -1,  'switched sign' );
    is( $sw->switched(1), $pd, 'switched back' );
    my ( $sm, $extra ) = $pd->smoothed(0);
    is( [ $sm->crossing_count, $sm->component_count, $extra ], [ 2, 2, 0 ], 'smoothed' );
    my $kink = $Pd->new( [ [ 1, 1, 2, 2 ] ] );
    is( $kink->sign(0), 1, 'kink sign' );
    my ( $u, $n ) = $kink->smoothed(0);
    is( [ $u, $n ], [ $Pd->unknot, 1 ], 'kink smoothed' );
    ok( caught( sub { $pd->switched(3) } ) && caught( sub { $pd->smoothed(3) } ), 'out of range' );
};

subtest 'PdCode refusals' => sub {
    my $bad = sub {
        my ($c) = @_;
        my $e = caught( sub { $Pd->new($c) } );
        $e && $e->name eq "crossings";
    };
    ok( $bad->( [ [ 1, 2, 3, 4 ] ] ),                                 'label out of range' );
    ok( $bad->( [ [ 1, 1, 1, 2 ] ] ),                                 'label thrice' );
    ok( $bad->( [ [ 2, 4, 5, 1 ], [ 4, 6, 3, 5 ], [ 6, 2, 1, 3 ] ] ), 'no orientation' );
    ok( $bad->( [ [ 0, 1, 1, 2 ] ] ),                                 'zero label' );
    ok( $bad->( [ [ 1, 2, 1, 2 ] ] ),                                 'not planar' );
    my $r
        = $Roles->new( under_in => 1, under_out => 1, over_in => 2, over_out => 3, positive => 1 );
    ok( caught( sub { $Pd->from_oriented( [$r] ) } ), 'bad roles' );
    my $z
        = $Roles->new( under_in => 0, under_out => 1, over_in => 1, over_out => 0, positive => 1 );
    my $e = caught( sub { $Pd->from_oriented( [$z] ) } );
    is( $e->name, 'roles', 'zero incoming id' );
};

done_testing;

1;
