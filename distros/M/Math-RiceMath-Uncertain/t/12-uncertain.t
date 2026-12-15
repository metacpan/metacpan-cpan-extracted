package main;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin;
use lib "$FindBin::Bin/lib";
use POSIX      ();
use List::Util qw(max);
use JSON::PP   qw(decode_json);
use Carp       qw(croak);
use File::Temp qw(tempfile);
use Fixture    qw(rows close_enough);
use Math::RiceMath::Uncertain
    qw(covariance correlation covariance_matrix correlated_values erf erfc gamma);
my $u     = 'Math::RiceMath::Uncertain::Uncertain';
my $count = 0;

my ( $tfh, $path ) = tempfile( UNLINK => 1 );
print {$tfh} "# generated in memory\nvalue\toptional\n", POSIX::nan(), "\t-\ninf\t-inf\n";
close $tfh;
my $tab = rows($path);
ok( POSIX::isnan( Fixture::number( $tab->[0]{value} ) ), 'reader NaN' );
is( $tab->[0]{optional}, undef,              'reader missing' );
is( $tab->[1]{value},    POSIX::HUGE_VAL(),  'reader infinity' );
is( $tab->[1]{optional}, -POSIX::HUGE_VAL(), 'reader negative infinity' );

for my $f ( \&erf, \&erfc, \&gamma ) {
    ok( POSIX::isnan( $f->( $u->new( POSIX::nan(), 0 ) )->std_dev() ),
        'undefined derivative survives zero deviation' );
    is( $f->( $u->exact( POSIX::nan() ) )->std_dev(), 0, 'exact edge has zero deviation' );
    $count++;
}
for my $bad ( -1, POSIX::nan() ) {
    isa_ok( dies { $u->new( 0, $bad ) }, ['Math::RiceMath::Uncertain::Error::InvalidStdDev'] );
}

my $outside  = POSIX::nextafter( 1e-12, POSIX::HUGE_VAL() );
my @matrices = (
    [],
    [ [0] ],
    [ [4] ],
    [ [ 4, 2, -2 ], [ 2, 10, 5 ], [ -2, 5, 21 ] ],
    [ [ 4, 0,  0 ], [ 0, 9,  9 ], [  0, 9, 25 ] ],
    [ [ 4, 0 ],     [ 0,     -2e-12 ] ],
    [ [ 0, 0 ],     [ 1e-12,  1 ] ],
    [ [ 0, 1e-12 ], [ 1e-12,  1 ] ]
);
for my $s ( 1, 1e-200, 1e200 ) {
    push @matrices, [ [ 4 * $s, 2 * $s ], [ 2 * $s, 9 * $s ] ],
        [ [ 4 * $s, -2 * $s ], [ -2 * $s, $s ] ], [ [ 0, 0 ], [ 0, $s ] ];
}
for my $m (@matrices) {
    my $v       = correlated_values( [ 0 .. $#{$m} ], $m );
    my $out     = covariance_matrix($v);
    my @entries = map { @{$_} } @{$m};
    my $scale   = max( 0, map { abs($_) } @entries );
    for my $i ( 0 .. $#{$m} ) {
        for my $j ( 0 .. $#{$m} ) {
            ok( close_enough( $out->[$i][$j], $m->[$i][$j], $scale ), 'matrix tolerance' );
        }
    }
    $count++;
}

for my $case (
    [ [ [ 1, 0 ], [ 0, -$outside ] ],       'NotPositiveSemidefinite' ],
    [ [ [ 0, $outside ], [ $outside, 1 ] ], 'NotPositiveSemidefinite' ],
    [ [],                                   'DimensionMismatch' ],
    [ [ [1], [0] ], 'DimensionMismatch' ],
    [ [ [ 1,            1 ], [ 0, 1 ] ],                 'NotSymmetric' ],
    [ [ [ -1,           0 ], [ 0, 1 ] ],                 'NotPositiveSemidefinite' ],
    [ [ [ 0,            1 ], [ 1, 1 ] ],                 'NotPositiveSemidefinite' ],
    [ [ [ 1,            2 ], [ 2, 1 ] ],                 'NotPositiveSemidefinite' ],
    [ [ [ POSIX::nan(), 0 ], [ 0, 1 ] ],                 'NonFiniteCovariance' ],
    [ [ [ 1,            0 ], [ 0, POSIX::HUGE_VAL() ] ], 'NonFiniteCovariance' ]
    )
{
    isa_ok(
        dies { correlated_values( [ 0, 0 ], $case->[0] ) },
        ["Math::RiceMath::Uncertain::Error::$case->[1]"]
    );
    $count++;
}
for my $s ( 0.3, 1e-200, 1e200 ) {
    my $x = $u->new( 2, $s );
    ok( close_enough( correlation( $x,      $x ),        1 ), 'scaled correlation' );
    ok( close_enough( correlation( erf($x), erfc($x) ), -1 ), 'shared opposite slopes' );
    is( covariance( $x, $u->new( 2, $s ) ), 0, 'independent covariance' );
    ok( POSIX::isnan( correlation( $x, $u->exact(0) ) ), 'exact correlation undefined' );
    $count++;
}

# Given both committed oracle routes, when special functions run, then Rust tolerances hold.
sub replay_math {
    my ($route) = @_;
    open my $cfh, '<', File::Spec->catfile( $FindBin::Bin, 'fixtures', 'cases_math.json' )
        or croak $!;
    my $cases = decode_json( do { local $/ = undef; <$cfh> } )->{cases};
    close $cfh;
    ## no critic (InputOutput::RequireBriefOpen) -- Stream oracle rows while replaying them.
    open my $fh, '<', File::Spec->catfile( $FindBin::Bin, 'fixtures', "math_$route.jsonl" )
        or croak $!;
    my $header = decode_json( scalar <$fh> );
    while ( my $line = <$fh> ) {
        my $r = decode_json($line);
        my $c = $cases->[ $r->{id} ];
        next if $c->{composed} || $r->{function} !~ /\A(?:erf|erfc|gamma)\z/x;
        next if $r->{"${route}_outcome"} ne 'values';
        my $f   = __PACKAGE__->can( $r->{function} );
        my $v   = $f->( correlated_values( $c->{nominals}, $c->{covariance} )->[0] );
        my $tol = $header->{tolerance_rel_by_function}{ $r->{function} }
            // $header->{tolerance_rel};
        for my $field (qw(nominal std_dev)) {
            next if $route eq 'x' && $r->{x_skip}{$field};
            my $b = Fixture::number( $r->{$field} );
            ok( close_enough( $v->$field(), $b, $b == 0 ? 1 : abs($b), $tol ),
                "$route $r->{id} $field" );
        }
        $count++;
    }
    close $fh;
    return;
}
replay_math($_) for qw(o x);
diag("Replayed $count rows");
done_testing;
1;
