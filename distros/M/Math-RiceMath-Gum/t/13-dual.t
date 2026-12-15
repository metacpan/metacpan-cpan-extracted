package main;

use strict;
use warnings;
use Test2::V0;
use Carp    qw(croak);
use FindBin qw($Bin);
use File::Spec;
use lib "$FindBin::Bin/../lib", "$FindBin::Bin/lib";
use Fixture             qw(read_rows num check_error check_value);
use Math::RiceMath::Gum qw(sensitivity_coefficients mixed_derivatives);
use Math::RiceMath::Gum::Dual;
use Math::RiceMath::Gum::Jet;
use Math::RiceMath::Gum::Scalar;

my $EPS   = 2.220446049250313e-16;
my $EPS32 = 1.1920928955078125e-07;

# The measurement models of tests/common/models.rs.
my %MODEL = (
    linear    => sub { $_[0] + 2 * $_[1] - 3 * $_[2] },
    product   => sub { $_[0] * $_[1] / $_[2] },
    power     => sub { $_[0]->powi(2) * $_[1]->sqrt / $_[2]->powi(3) },
    decay     => sub { $_[0] * ( -( $_[1] * $_[2] ) )->exp },
    trig      => sub { $_[0] * $_[1]->sin + ( $_[0] * $_[1] )->cos },
    log_ratio => sub { $_[2] * ( $_[0] / $_[1] )->ln },
    gauge     => sub { ( $_[0] * ( 1 + $_[1] * $_[2] ) + $_[3] ) / ( 1 + $_[4] * $_[2] ) },
    product2  => sub { $_[0] * $_[1] },
    first     => sub { $_[0] },
    square    => sub { $_[0] * $_[0] },
);

sub model {
    my ($variant) = @_;
    my ($name)    = split m{/}x, $variant;
    my $code      = $MODEL{$name} or croak "not a model: $name";
    return Math::RiceMath::Gum::Model->new( 'eval' => sub { $code->( @{ $_[0] } ) } );
}

sub args {
    my ( $text, $is32 ) = @_;
    return [ map { $is32 ? unpack( 'f', pack( 'f', num($_) ) ) : num($_) } split /,/x, $text ];
}

# Returns the value of one row; the function name picks the call.
sub run_row {
    my ($row) = @_;
    my $x     = args( $row->{args}, $Math::RiceMath::Gum::Combine::PRECISION == 32 );
    my $m     = model( $row->{variant} );
    my @parts = split m{/}x, $row->{variant};
    my $n     = @{$x};
    if ( $row->{function} eq 'sensitivity_coefficients' ) {
        my @c = (0) x $n;
        my $y = sensitivity_coefficients( $m, $x, [ (0) x $n ], \@c );
        return $parts[-1] eq 'y' ? $y : $c[ substr( $parts[-1], 1 ) ];
    }
    my ( $i, $j ) = map { substr $_, 1 } @parts[ 1, 2 ];
    return mixed_derivatives( $m, $x, $i, $j, [ (0) x $n ] )->{ $parts[3] };
}

sub replay {
    my ( $file, $eps, $is32 ) = @_;
    local $Math::RiceMath::Gum::Combine::PRECISION = $is32 ? 32 : 64;
    my ( $rows, @fail ) = (0);
    for my $row ( @{ read_rows( File::Spec->catfile( $Bin, 'fixtures', $file ) ) } ) {
        next if $row->{function} !~ /^(?:sensitivity_coefficients|mixed_derivatives)$/x;
        $rows++;
        my $y   = eval { run_row($row) };
        my $err = $@;
        my $why
            = $row->{error} ne q{-} ? check_error( $row->{error}, $err )
            : $err ne q{}           ? "unexpected error $err"
            :                         check_value( $row, $y, $eps );
        push @fail, "$row->{function} $row->{variant} $row->{args}: $why" if $why;
    }
    return ( $rows, \@fail );
}

my $total = 0;
for my $case ( [ 'values.tsv', $EPS, 0 ], [ 'values_f32.tsv', $EPS32, 1 ] ) {
    my ( $rows, $fail ) = replay( @{$case} );
    is( $fail, [],
        "$case->[0]: every row of sensitivity_coefficients and mixed_derivatives passes" );
    is( $rows, 453, "$case->[0]: all 453 rows replayed" );
    $total += $rows;
}
diag("rows replayed: $total");

# One edge input of the Rust unit tests per function.
my $square = Math::RiceMath::Gum::Model->new( 'eval' => sub { $_[0][0] * $_[0][0] } );
my @c      = (0);
is( sensitivity_coefficients( $square, [3], [0], \@c ), 9, 'sensitivity_coefficients: value' );
is( \@c, [6], 'sensitivity_coefficients: derivative of x * x' );
isa_ok(
    dies { sensitivity_coefficients( $square, [3], [ 0, 0 ], \@c ) },
    ['Math::RiceMath::Gum::Error::InvalidInput'],
    'sensitivity_coefficients: wrong work length'
);
my $d = mixed_derivatives( $square, [1.5], 0, 0, [0] );
is( [ @{$d}{qw(value d_i d_ii d_iii)} ], [ 2.25, 3, 2, 0 ], 'mixed_derivatives: x * x at 1.5' );
isa_ok(
    dies { mixed_derivatives( $square, [1.5], 1, 0, [0] ) },
    ['Math::RiceMath::Gum::Error::InvalidInput'],
    'mixed_derivatives: i out of range'
);

for my $index ( [ -1, 0 ], [ 0, -1 ] ) {
    isa_ok(
        dies { mixed_derivatives( $square, [1.5], @{$index}, [0] ) },
        ['Math::RiceMath::Gum::Error::InvalidInput'],
        'mixed_derivatives: negative index'
    );
}

done_testing;

1;
