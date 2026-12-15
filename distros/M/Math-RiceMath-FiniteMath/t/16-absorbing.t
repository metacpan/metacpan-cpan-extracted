package main;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Fixture                    qw(read_fixture parse_list within_o);
use Math::RiceMath::FiniteMath qw(add multiply power is_row_stochastic distribution_after
    stationary_distribution fundamental_matrix expected_steps absorption_probabilities value);
my @names = qw(add multiply power is_row_stochastic distribution_after stationary_distribution
    fundamental_matrix expected_steps absorption_probabilities);
my $E = 'Math::RiceMath::FiniteMath::Error';

sub matrix_call {
    my ( $fn, $n, @args ) = @_;
    my %extra = map { ( $_ => 1 ) }
        qw(add multiply power is_row_stochastic distribution_after absorption_probabilities);
    my $other = $extra{$fn} ? shift @args : 0;
    return is_row_stochastic( $n, \@args, $other ) if $fn eq 'is_row_stochastic';
    my $cols   = $fn eq 'multiply'                 ? shift @args : $other;
    my $size   = $fn eq 'add' || $fn eq 'multiply' ? $n * $other : $n * $n;
    my @a      = splice @args, 0, $size;
    my %length = (
        add                      => $size,
        multiply                 => $n * $cols,
        absorption_probabilities => $n * $cols,
        power                    => $size,
        fundamental_matrix       => $size
    );
    my @out       = (0) x ( $length{$fn} || $n );
    my %workspace = (
        distribution_after       => $n,
        absorption_probabilities => 3 * $size,
        expected_steps           => 2 * $size + $n,
        stationary_distribution  => 2 * $size + $n
    );
    my @work = (0) x ( $workspace{$fn} || 2 * $size );
    add( $n, $other, \@a, \@args, \@out )                        if $fn eq 'add';
    multiply( $n, $other, $cols, \@a, \@args, \@out )            if $fn eq 'multiply';
    power( $n, \@a, $other, \@out, \@work )                      if $fn eq 'power';
    distribution_after( $n, \@a, \@args, $other, \@out, \@work ) if $fn eq 'distribution_after';
    absorption_probabilities( $n, $cols, \@a, \@args, \@out, \@work )
        if $fn eq 'absorption_probabilities';
    fundamental_matrix( $n, \@a, \@out, \@work )      if $fn eq 'fundamental_matrix';
    expected_steps( $n, \@a, \@out, \@work )          if $fn eq 'expected_steps';
    stationary_distribution( $n, \@a, \@out, \@work ) if $fn eq 'stationary_distribution';
    return @out;
}
sub as_f32 { my ($v) = @_; return unpack q{f}, pack q{f}, $v }
my %wanted   = map { ( $_ => 1 ) } @names;
my $replayed = 0;

# Given both fixture sets, when all nine functions run, then match Rust values and error variants.
for my $file (qw(finite.tsv finite_f32.tsv)) {
    my $f32 = $file eq 'finite_f32.tsv';
    my $eps = $f32 ? 2**-23 : 2**-52;
    my %counts;
    for my $row ( @{ read_fixture( File::Spec->catfile( $Bin, q{fixtures}, $file ) ) } ) {
        next if !$wanted{ $row->{function} };
        $counts{ $row->{function} }++;
        $replayed++;
        my $label = "$file $row->{function} $row->{case}";
        my @args  = @{ parse_list( $row->{args} ) };
        @args = map { as_f32($_) } @args if $f32;
        my $run = sub { return matrix_call( $row->{function}, @args ) };
        if ( $row->{o} =~ m{\Aerr:([^:]+)(?::(.+))?\z}msx ) {
            my ( $kind, $name ) = ( $1, $2 );
            my $err = dies { $run->() };
            isa_ok( $err, ["${E}::$kind"], $label );
            is( $err->{name}, $name, "$label input" ) if defined $name;
            next;
        }
        my @y = $run->();
        @y = map { value( as_f32($_) ) } @y if $f32;
        my @o     = @{ parse_list( $row->{o} ) };
        my @scale = @{ parse_list( $row->{scale} ) };
        my $ok    = @y == @o;
        for my $i ( 0 .. $#o ) {
            $ok &&= within_o( $y[$i], $o[$i], $row->{k}, $eps, $scale[ @scale > 1 ? $i : 0 ] );
        }
        ok( $ok, $label );
    }
    is( [ sort keys %counts ], [ sort @names ], "$file covers nine functions" );
}
note "replayed $replayed rows";

# Given Rust edge inputs, when evaluated, then validation and arithmetic match.
my @out  = (0);
my @work = (0) x 3;
my $max  = 1.7976931348623157e308;
isa_ok( dies { add( 1, 1, [$max], [$max], \@out ) },      ["${E}::NoValue"], 'add overflow' );
isa_ok( dies { multiply( 1, 1, 1, [$max], [2], \@out ) }, ["${E}::NoValue"], 'multiply overflow' );
power( 1, [$max], 1, \@out, [ 0, 0 ] );
is( \@out, [$max], 'power one avoids unnecessary squaring' );
ok( is_row_stochastic( 1, [1], 0 ), 'one-state stochastic' );
distribution_after( 1, [-2], [1], 1, \@out, [0] );
is( \@out, [-2], 'distribution accepts signed matrix' );
stationary_distribution( 1, [1], \@out, \@work );
is( \@out, [1], 'one-state stationary distribution' );
isa_ok( dies { fundamental_matrix( 1, [1], \@out, [ 0, 0 ] ) },
    ["${E}::Singular"], 'singular fundamental' );
isa_ok( dies { expected_steps( 0, [], [], [] ) }, ["${E}::InvalidInput"], 'zero transient count' );
isa_ok( dies { absorption_probabilities( 1, 0, [0], [], [], [] ) },
    ["${E}::InvalidInput"], 'zero absorbing count' );
done_testing;
1;
