package main;
use strict;
use warnings;
use Test2::V0;
use FindBin ();
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";
use Fixture;
use Math::RiceMath::Knots ();
my $Pd     = 'Math::RiceMath::Knots::Pd::PdCode';
my $Br     = 'Math::RiceMath::Knots::Braid';
my %MODULE = map { $_ => 'Dehornoy' }
    qw(handle_reduce is_trivial_braid braids_equal sigma_compare burau_matrix);
$MODULE{$_} = 'Diagram' for qw(component_count writhe linking_number);
$MODULE{$_} = 'Bracket'
    for
    qw(kauffman_bracket jones_polynomial all_a_state_circles all_b_state_circles is_plus_adequate is_minus_adequate);
sub laurent { my ($p) = @_; return $p->is_zero ? [] : [ $p->low_exponent, @{ $p->coefficients } ] }

sub run_row {
    my ($r)  = @_;
    my $f    = $r->{function};
    my $call = "Math::RiceMath::Knots::$MODULE{$f}"->can($f);
    if ( $MODULE{$f} ne 'Dehornoy' ) {
        my $pd   = $Pd->new( Fixture::crossings( $r->{pd} ) );
        my @ints = defined $r->{ints} ? split m{;}xms, $r->{ints} : ();
        my $v    = $call->( $pd, @ints );
        return ref $v ? laurent($v) : [ 0 + $v ];
    }
    my $a = $Br->new( Fixture::braid( $r->{braid}, 0 ) );
    if ( $f eq 'burau_matrix' ) {
        my $n = $a->strands;
        my @out
            = map { Math::RiceMath::Knots::LaurentPoly()->one } 1 .. ( $r->{ints} // ( $n * $n ) );
        $call->( $a, \@out );
        return [ $n, map { ( scalar @{ $_->coefficients }, @{ laurent($_) } ) } @out ];
    }
    my @args = ($a);
    push @args, $Br->new( Fixture::braid( $r->{braid}, 1 ) )
        if $f eq 'braids_equal' || $f eq 'sigma_compare';
    my $v = $call->(@args);
    return ref $v ? [ $v->strands, @{ $v->letters } ] : [ 0 + $v ];
}

sub replay {
    my %counts;
    for my $file ( 'exact.tsv',
        map {"$_.tsv"} qw(adequacy arf braid_index burau coloring_mod kinks) )
    {
        for my $r ( Fixture::read_data($file) ) {
            next if !exists $MODULE{ $r->{function} };
            my $got   = eval { run_row($r) };
            my $err   = $@;
            my $label = "$r->{function} $r->{case}";
            if ( defined $r->{error} ) {
                ok( Fixture::error_ok( $r->{error}, $err ), $label ) or diag("$err");
            }
            else {
                for my $route ( grep { defined $r->{$_} } qw(o x) ) {
                    ok( $got && Fixture::exact_ok( $got, $r->{$route} ), "$label $route" )
                        or diag("$err");
                }
            }
            $counts{ $r->{function} }++;
        }
    }
    for my $f ( sort keys %MODULE ) {
        ok( $counts{$f} || !Fixture::in_checkout(), "$f fixture rows: @{[$counts{$f} // 0]}" );
    }
    return;
}
replay();
subtest 'empty and boundary inputs' => sub {
    my $e    = $Br->new( 3, [] );
    my %edge = (
        handle_reduce =>
            sub { is( Math::RiceMath::Knots::handle_reduce($e)->letters, [], 'empty word' ) },
        is_trivial_braid => sub { ok( Math::RiceMath::Knots::is_trivial_braid($e),   'identity' ) },
        braids_equal     => sub { ok( Math::RiceMath::Knots::braids_equal( $e, $e ), 'equal' ) },
        sigma_compare    =>
            sub { is( Math::RiceMath::Knots::sigma_compare( $e, $e ), 0, 'equal order' ) },
        burau_matrix => sub {
            my @out = (undef) x 10;
            is( Math::RiceMath::Knots::burau_matrix( $e, \@out ), 9, 'matrix count' );
            ok( !defined $out[9], 'tail untouched' );
        },
        linking_number => sub {
            my $err
                = eval { Math::RiceMath::Knots::linking_number( $Pd->unknot, 0, 0 ); 1 }
                ? undef
                : $@;
            ok( Fixture::error_ok( 'InvalidInput:j', $err ), 'same component refused' );
        },
    );
    for my $f ( sort keys %MODULE ) {
        if ( exists $edge{$f} ) { $edge{$f}->(); next }
        my $v = Math::RiceMath::Knots->can($f)->( $Pd->unknot );
        is( ref $v ? laurent($v) : 0 + $v,
            ref $v ? [ 0, 1 ]    : ( $f eq 'writhe' ? 0 : 1 ),
            "$f unknot"
        );
    }
};
done_testing;
1;
