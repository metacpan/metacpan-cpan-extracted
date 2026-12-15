package main;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";
use Fixture qw(read_rows num check_error check_value);
use Math::RiceMath::Gum
    qw(normal_cdf normal_quantile uniform_open sample second_order_standard_uncertainty);

# SplitMix64 from tests/common/rng.rs; integer arithmetic wraps at 64 bits.
sub generator {
    my ($state) = @_;
    return Math::RiceMath::Gum::RandomSource->new(
        next_u64 => sub {
            { use integer; $state += unpack( 'Q>', pack( 'H*', '9E3779B97F4A7C15' ) ); }
            my $z = $state ^ ( $state >> 30 );
            { use integer; $z *= unpack( 'Q>', pack( 'H*', 'BF58476D1CE4E5B9' ) ); }
            $z ^= $z >> 27;
            { use integer; $z *= unpack( 'Q>', pack( 'H*', '94D049BB133111EB' ) ); }
            return $z ^ ( $z >> 31 );
        }
    );
}
my $ROUND  = Math::RiceMath::Gum::Combine->can('_round');
my %fields = (
    normal      => [qw(mean standard_deviation)],
    rectangular => [qw(lower upper)],
    triangular  => [qw(lower mode upper)],
    arcsine     => [qw(lower upper)],
    student_t   => [qw(mean scale degrees_of_freedom)]
);
my %models = (
    linear    => sub { $_[0] + 2 * $_[1] - 3 * $_[2] },
    product   => sub { $_[0] * $_[1] / $_[2] },
    power     => sub { $_[0]->powi(2) * $_[1]->sqrt / $_[2]->powi(3) },
    decay     => sub { $_[0] * ( -( $_[1] * $_[2] ) )->exp },
    trig      => sub { $_[0] * $_[1]->sin + ( $_[0] * $_[1] )->cos },
    log_ratio => sub { $_[2] * ( $_[0] / $_[1] )->ln },
    gauge     => sub { ( $_[0] * ( 1 + $_[1] * $_[2] ) + $_[3] ) / ( 1 + $_[4] * $_[2] ) },
    product2  => sub { $_[0] * $_[1] },
    first     => sub { $_[0] },
    square    => sub { $_[0] * $_[0] }
);

sub run_row {
    my ($row) = @_;
    my @a  = map { $ROUND->( num($_) ) } split /,/x, ( $row->{args} eq q{-} ? q{} : $row->{args} );
    my $fn = $row->{function};
    return normal_cdf( $a[0] )                       if $fn eq 'normal_cdf';
    return normal_quantile( $a[0] )                  if $fn eq 'normal_quantile';
    return uniform_open( substr $row->{variant}, 1 ) if $fn eq 'uniform_open';
    if ( $fn eq 'sample' ) {
        my ( $kind, $parameter_set, $seed, $index ) = split m{/}x, $row->{variant};
        my %d;
        @d{ @{ $fields{$kind} } } = @a;
        my $d   = Math::RiceMath::Gum::Distribution->new( kind => $kind, %d );
        my $rng = generator( substr $seed, 1 );
        my $y;
        $y = sample( $d, $rng ) for 0 .. substr( $index, 1 );
        return $y;
    }
    my ($name) = split m{/}x, $row->{variant};
    my $m      = Math::RiceMath::Gum::Model->new( eval => sub { $models{$name}->( @{ $_[0] } ) } );
    my $n      = $row->{n};
    return second_order_standard_uncertainty( $m, [ splice @a, 0, $n ], \@a, [ (0) x $n ] );
}
my @functions
    = qw(normal_cdf normal_quantile uniform_open sample second_order_standard_uncertainty);
my %wanted = map { $_ => 1 } @functions;
my $total  = 0;
for my $case ( [ 'values.tsv', 64, 278 ], [ 'values_f32.tsv', 32, 273 ] ) {
    local $Math::RiceMath::Gum::Combine::PRECISION = $case->[1];
    my @fail;
    my $rows = 0;
    for my $row ( @{ read_rows("$Bin/fixtures/$case->[0]") } ) {
        next
            if !$wanted{ $row->{function} };
        $rows++;
        $total++;
        my $y   = eval { run_row($row) };
        my $err = $@;
        my $why
            = $row->{error} ne q{-} ? check_error( $row->{error}, $err )
            : $err ne q{}           ? "unexpected error $err"
            : check_value( $row, $y, 2**( 1 - $case->[1] + ( $case->[1] == 64 ? 11 : 8 ) ) );
        push @fail, "$row->{function} $row->{variant}: $why" if $why;
    }
    is( \@fail, [],         "$case->[0]: every row and error class passes" );
    is( $rows,  $case->[2], 'all five functions replayed' );
}
diag("rows replayed: $total");
is( normal_cdf( num('-inf') ),            0,            'normal_cdf: negative infinity' );
is( normal_quantile(0.5),                 0,            'normal_quantile: median' );
is( uniform_open('18446744073709551615'), 1 - 2**(-53), 'uniform_open: maximum word' );
my $D        = 'Math::RiceMath::Gum::Distribution';
my $INVALID  = 'Math::RiceMath::Gum::Error::InvalidInput';
my $reversed = $D->new( kind => 'rectangular', lower => 2, upper => 1 );
isa_ok( dies { sample( $reversed, generator(3) ) }, [$INVALID], 'sample: reversed bounds' );
my $m = Math::RiceMath::Gum::Model->new( eval => sub { $_[0][0] * $_[0][1] } );
is( second_order_standard_uncertainty( $m, [ 0, 0 ], [ 0.5, 2 ], [ 0, 0 ] ),
    1, 'second order: zero first derivatives' );
my $draws  = 0;
my $reject = Math::RiceMath::Gum::RandomSource->new(
    next_u64 => sub { return ++$draws % 2 ? 0 : 1 << 63 } );
my $t = $D->new( kind => 'student_t', mean => 0, scale => 1, degrees_of_freedom => 2 );
isa_ok(
    dies { sample( $t, $reject ) },
    ['Math::RiceMath::Gum::Error::NoConvergence'],
    'gamma rejection limit'
);
is( $draws, 2002, 'gamma consumes bounded draws' );
done_testing;
1;
