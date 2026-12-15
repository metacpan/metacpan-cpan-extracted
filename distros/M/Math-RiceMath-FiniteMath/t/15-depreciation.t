package main;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Fixture                    qw(read_fixture parse_list within_o);
use Math::RiceMath::FiniteMath qw(value
    straight_line declining_balance double_declining_balance sum_of_years_digits
    simple_interest compound_amount continuous_amount effective_rate nominal_rate time_to_multiple
    determinant solve inverse);

my $E = 'Math::RiceMath::FiniteMath::Error';

# The linear-system rows hold n, then a (n*n values), then b (n values, solve only).
sub linsys_call {
    my ( $fn, $n, @rest ) = @_;
    my $size = $n * $n;
    my @a    = splice @rest, 0, $size;
    my @out  = (0) x ( $fn eq 'inverse' ? $size : $n );
    my @work = (0) x $size;
    return determinant( $n, \@a, \@work )    if $fn eq 'determinant';
    inverse( $n, \@a, \@out, \@work )        if $fn eq 'inverse';
    solve( $n, \@a, [@rest], \@out, \@work ) if $fn eq 'solve';
    return \@out;
}

my @linsys = qw(determinant solve inverse);
my %call   = map { ( $_ => Math::RiceMath::FiniteMath->can($_) ) }
    qw(straight_line declining_balance double_declining_balance
    sum_of_years_digits simple_interest compound_amount continuous_amount effective_rate
    nominal_rate time_to_multiple);
for my $name (@linsys) {
    $call{$name} = sub { linsys_call( $name, @_ ) }
}

sub as_f32 { my ($value) = @_; return unpack q{f}, pack q{f}, $value }

# Given all fixture rows, when replayed, then match the Rust tolerance or error class.
my $replayed = 0;
for my $file (qw(finite.tsv finite_f32.tsv)) {
    my $f32 = $file eq 'finite_f32.tsv';
    my $eps = $f32 ? 2**-23 : 2**-52;
    my %counts;
    for my $row ( @{ read_fixture( File::Spec->catfile( $Bin, q{fixtures}, $file ) ) } ) {
        my $fn = $call{ $row->{function} } or next;
        $counts{ $row->{function} }++;
        $replayed++;
        my $label = "$file $row->{function} $row->{case}";
        my @args  = @{ parse_list( $row->{args} ) };
        @args = map { as_f32($_) } @args if $f32;
        my $run = sub {
            my @r = ( $fn->(@args) );
            @r = @{ $r[0] } if ref $r[0];
            return $f32 ? map { value( as_f32($_) ) } @r : @r;
        };
        if ( $row->{o} =~ m{\Aerr:([^:]+)(?::(.+))?\z}msx ) {
            my ( $kind, $name ) = ( $1, $2 );
            my $error = dies { $run->() };
            isa_ok( $error, ["${E}::$kind"], $label );
            is( $error->{name}, $name, "$label input" ) if defined $name;
            next;
        }
        my @y     = $run->();
        my @o     = @{ parse_list( $row->{o} ) };
        my @scale = @{ parse_list( $row->{scale} ) };
        my $ok    = @y == @o;
        for my $i ( 0 .. $#o ) {
            $ok &&= within_o( $y[$i], $o[$i], $row->{k}, $eps, $scale[ @scale > 1 ? $i : 0 ] );
        }
        ok( $ok, "$label O" );
    }
    is( [ sort keys %counts ], [ sort keys %call ], "$file has rows of all 13 functions" );
}
note "replayed $replayed rows";

# Given edge inputs of the Rust unit tests, when evaluated, then results and errors match Rust.
is( straight_line( 120, 20, 5 ),               20,  'straight line example' );
is( declining_balance( 100, 0, 5, 1 ),         100, 'zero salvage in period 1' );
is( declining_balance( 100, 0, 5, 2 ),         0,   'zero salvage after period 1' );
is( double_declining_balance( 100, 20, 5, 1 ), 40,  'double declining example' );
is( double_declining_balance( 100, 20, 1, 1 ), 80,  'life 1 takes the remaining amount' );
is( sum_of_years_digits( 120, 20, 4, 1 ),      40,  'sum of years example' );
is( simple_interest( 100, 0.05, 2 ),           10,  'simple interest example' );
is( continuous_amount( 100, 0, 2 ),            100, 'continuous zero rate' );
is( time_to_multiple( 1, 2 ),                  1,   'doubling at 100 percent' );
isa_ok( dies { time_to_multiple( 0, 1 ) }, ["${E}::NoValue"],      'zero rate has no value' );
isa_ok( dies { effective_rate( 0.1, 0 ) }, ["${E}::InvalidInput"], 'zero periods' );
ok( abs( nominal_rate( 0.1025, 2 ) - 0.1 ) <= 16 * 2**-52 * 0.1,         'nominal rate example' );
ok( abs( compound_amount( 100, 0.1, 1, 2 ) - 121 ) <= 16 * 2**-52 * 121, 'compound example' );
isa_ok( dies { simple_interest( 1, 1, 9**9**9 ) }, ["${E}::InvalidInput"], 'infinite time' );
my @w = (0) x 4;
is( determinant( 2, [ 1, 2, 3, 4 ], \@w ), -2, 'determinant 2x2' );
isa_ok( dies { determinant( 2**32, [], [] ) }, ["${E}::InvalidInput"], 'n squared overflow' );
isa_ok( dies { inverse( 2, [ 1, 2, 2, 4 ], [ (0) x 4 ], \@w ) }, ["${E}::Singular"], 'singular' );
done_testing;
1;
