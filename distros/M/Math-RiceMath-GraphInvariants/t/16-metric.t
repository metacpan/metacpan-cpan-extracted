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
my @metric = qw(component_count diameter radius wiener_index girth triangle_count
    eccentricity center periphery is_bipartite odd_girth hyper_wiener_index degree_distance gutman_index);
my @spectra = qw(adjacency_spectrum laplacian_spectrum signless_laplacian_spectrum
    normalized_laplacian_spectrum);
my %wanted = map { $_ => 1 } @metric;
my $G      = 'Math::RiceMath::GraphInvariants::Graph';

sub replay_exact {
    my @rows = grep { $wanted{ $_->{function} } } @{ Fixture::read_table('exact.tsv') };
    open my $fh, '<', File::Spec->catfile( $RealBin, 'fixtures', 'metric_more.tsv' )
        or croak "open: $!";
    my @lines = <$fh>;
    close $fh or croak "close: $!";
    for my $line (@lines) {
        next if $line =~ /\A\#/xms;
        chomp $line;
        my %row;
        @row{qw(function case graph ints error o x)} = split /\t/xms, $line;
        $row{$_} = undef for grep { $row{$_} eq q{-} } keys %row;
        push @rows, \%row;
    }

    # Given exact rows, when called, then values and Rust error variants agree.
    for my $row (@rows) {
        my ( $got, $err );
        my $fn = Math::RiceMath::GraphInvariants->can( $row->{function} );
        eval { $got = $fn->( Fixture::graph( $row->{graph} =~ s/:-\z/:/rxms ), $row->{ints} ); 1; }
            or $err = $@;
        my $label = "$row->{function} $row->{case}";
        if ( defined $row->{error} ) {
            ok( Fixture::error_ok( $row->{error}, $err ), "$label error" );
            next;
        }
        ok( !$err, "$label succeeds" ) or next;
        is( "$got", $row->{$_}, "$label $_" ) for grep { defined $row->{$_} } qw(o x);
    }
    is( scalar @rows, 767, 'all exact metric rows replayed' );
    return scalar @rows;
}

sub replay_spectra {
    my $count = 0;

    # Given both spectrum tables, when called, then each oracle bound is met.
    for my $file (qw(values.tsv values_f32.tsv)) {
        my $type = $file =~ /f32/xms ? 'f32' : 'f64';
        for my $row ( @{ Fixture::read_table($file) } ) {
            my $fn  = Math::RiceMath::GraphInvariants->can( $row->{function} );
            my @out = (7) x $row->{ints};
            my ( $n, $err );
            eval { $n = $fn->( Fixture::graph( $row->{graph} =~ s/:-\z/:/rxms ), \@out ); 1; }
                or $err = $@;
            my $label = "$file $row->{function} $row->{case}";
            $count++;
            if ( defined $row->{error} ) {
                ok( Fixture::error_ok( $row->{error}, $err ), "$label error" );
                next;
            }
            ok( !$err, "$label succeeds" ) or next;
            my @head = @out[ 0 .. $n - 1 ];
            for my $col ( grep { defined $row->{$_} } qw(o x) ) {
                ok( Fixture::within(
                        Fixture::max_diff( \@head, Fixture::nums( $row->{$col} ) ),
                        $row->{k} * Fixture::eps($type) * $row->{scale}
                    ),
                    "$label $col bound"
                );
            }
        }
    }
    is( $count, 424, 'all spectrum fixture rows replayed' );
    return $count;
}

sub edge_cases {

    # Given empty or singleton graphs, when each metric runs, then its boundary contract holds.
    for my $name (@metric) {
        my $fn = Math::RiceMath::GraphInvariants->can($name);
        if ( $name eq 'eccentricity' || $name eq 'girth' || $name eq 'odd_girth' ) {
            my $err = dies { $fn->( $G->empty(0), 0 ) };
            ok( Fixture::error_ok( $name eq 'eccentricity' ? 'InvalidInput:v' : 'NoValue', $err ),
                "$name empty" );
            next;
        }
        my $want = $name =~ /center|periphery|component_count|is_bipartite/xms ? 1 : 0;
        is( $fn->( $G->empty(1) ), $want, "$name singleton" );
    }

    # Given caller buffers, when spectra run, then short buffers fail and tails survive.
    for my $name (@spectra) {
        my $fn  = Math::RiceMath::GraphInvariants->can($name);
        my @out = ( 7, 7, 7 );
        is( $fn->( $G->empty(1), \@out ), 1,           "$name count" );
        is( \@out,                        [ 0, 7, 7 ], "$name isolate and tail" );
        is( $fn->( $G->empty(0), \@out ), 0,           "$name empty" );
        is( \@out,                        [ 0, 7, 7 ], "$name empty leaves buffer intact" );
        my @short = (7);
        ok( Fixture::error_ok( 'InvalidInput:out', dies { $fn->( $G->path(2), \@short ) } ),
            "$name short nonempty" );
        is( \@short, [7], "$name short leaves buffer intact" );
    }
    return;
}
my $count = replay_exact() + replay_spectra();
note("Replayed $count fixture rows");
edge_cases();
done_testing();
1;
