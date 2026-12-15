package main;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin;
use lib "$FindBin::Bin/lib";
use Fixture                   qw(close_enough);
use JSON::PP                  qw(decode_json);
use Carp                      qw(croak);
use POSIX                     ();
use Math::RiceMath::Uncertain qw(UncertainN);

sub read_text {
    my ($path) = @_;
    open my $fh, '<', File::Spec->catfile( $FindBin::Bin, 'fixtures', $path ) or croak $!;
    local $/ = undef;
    my $text = <$fh>;
    close $fh;
    return $text;
}

sub evaluate {
    my ( $node, $inputs ) = @_;
    return $inputs->[ $node->{input} ]               if exists $node->{input};
    return UncertainN->exact( 4, $node->{constant} ) if exists $node->{constant};
    my @args = map { evaluate( $_, $inputs ) } @{ $node->{args} };
    my $op   = $node->{op};
    $args[1] = $args[1]->nominal() if $op =~ /\A(?:log|powi|powf)\z/x;
    my $a = shift @args;
    return $a->$op(@args);
}
my $count = 0;

# Given the fixed Rust replay cases, when evaluated, then both independent oracle routes agree.
for my $kind (qw(arith math)) {
    my $cases = decode_json( read_text("cases_$kind.json") )->{cases};
    for my $route (qw(x o)) {
        my @rows   = map { decode_json($_) } split /\n/x, read_text("${kind}_${route}.jsonl");
        my $header = shift @rows;
        for my $case ( @{$cases} ) {
            my $row = shift @rows;
            next if @{ $case->{nominals} } > 4;
            is( $row->{id}, $case->{id}, 'oracle identity' );
            my @nom = ( @{ $case->{nominals} }, (0) x ( 4 - @{ $case->{nominals} } ) );
            my @cov = map { [ @{$_}, (0) x ( 4 - @{$_} ) ] } @{ $case->{covariance} };
            push @cov, [ (0) x 4 ] while @cov < 4;
            my $v = evaluate( $case->{expression}, UncertainN->correlated( \@nom, \@cov ) );
            my @units
                = map { UncertainN->input( 4, $_, $nom[$_], 1 ) } 0 .. $#{ $case->{nominals} };
            my $d     = evaluate( $case->{expression}, \@units )->derivatives();
            my @got   = ( $v->nominal(), $v->std_dev(), @{$d}[ 0 .. $#units ] );
            my @want  = ( $row->{nominal}, $row->{std_dev}, @{ $row->{derivatives} // [] } );
            my @names = ( 'nominal', 'std_dev', map {"d$_"} 0 .. $#units );
            my $tol   = $header->{tolerance_rel_by_function}{ $case->{function} // q{} }
                // $header->{tolerance_rel};

            if ( $case->{undefined_derivative} ) {
                ok( POSIX::isnan( $got[1] ),                        'undefined derivative' );
                ok( close_enough( $got[0], $want[0], undef, $tol ), 'endpoint nominal' )
                    if $route eq 'o';
            }
            else {
                for my $i ( 0 .. $#want ) {
                    next if exists $row->{x_skip}{ $names[$i] };
                    my $scale = abs( 0 + $want[$i] ) || 1;
                    ok( close_enough( $got[$i], $want[$i], $scale, $tol ),
                        "$kind $route $case->{id} $names[$i]" );
                }
            }
            $count++;
        }
    }
}

# Given invalid fixed constructors, when called, then Rust None becomes undef.
ok( !defined UncertainN->input( 3, 3, 1,  1 ),           'index out of range' );
ok( !defined UncertainN->input( 3, 0, 1, -1 ),           'negative deviation' );
ok( !defined UncertainN->input( 3, 0, 1, POSIX::nan() ), 'NaN deviation' );
for my $cov ( [ [ 1, 0.5 ], [ 0, 1 ] ], [ [ 1, 2 ], [ 2, 1 ] ], [ [ POSIX::nan(), 0 ], [ 0, 1 ] ] )
{
    ok( !defined UncertainN->correlated( [ 0, 0 ], $cov ), 'invalid covariance' );
}
my $pair = UncertainN->correlated( [ 1, 2 ], [ [ 4, 2 ], [ 2, 1 ] ] );
is( $pair->[0]->covariance( $pair->[1] ), 2, 'singular covariance' );
my $x = UncertainN->input( 3, 0, 3, 0.4 );
is( $x->sub($x)->std_dev(),        0, 'identity cancels' );
is( $x->correlation( $x->neg() ), -1, 'negative correlation' );
ok( POSIX::isnan( $x->correlation( UncertainN->exact( 3, 1 ) ) ), 'zero spread correlation' );
is( UncertainN->correlated( [], [] ), [], 'empty basis' );
my $copy = $x->derivatives();
$copy->[0] = 99;
is( $x->derivatives(), [ 1, 0, 0 ], 'accessor preserves value' );

# Given inactive or undefined slopes, when combined, then Rust preserves their distinct behavior.
my $z = UncertainN->input( 2, 0, 0, 0 )->sqrt();
ok( POSIX::isnan( $z->std_dev() ), 'undefined active slope with zero deviation' );
is( UncertainN->exact( 2, 0 )->sqrt()->std_dev(), 0, 'inactive singular slope' );
my $huge = UncertainN->input( 2, 1, 1, POSIX::HUGE_VAL() );
ok( POSIX::isnan( $z->add($huge)->std_dev() ), 'NaN dominates infinity' );
my $large = UncertainN->input( 1, 0, 1, 1e200 );
is( $large->std_dev(), 1e200, 'scaled norm avoids squaring overflow' );
is( $large->mul(2)->div(2)->add(1)->sub(1)->std_dev(), 1e200, 'scalar arithmetic' );
diag("Replayed $count oracle rows, plus fixed constructor and identity edges");
done_testing;
1;
