package main;
use 5.020;
use strict;
use warnings;
use Carp    qw(croak);
use English qw(-no_match_vars);
use FindBin qw($Bin);
require Test2::V0;
Test2::V0->import;

if ( !-e "$Bin/../../.git" && !$ENV{RICEMATH_FLUID_CHANNEL_RESULTS} ) {
    plan( skip_all => 'repository fixture results required' );
}
use Math::RiceMath::FluidChannel ();
my @names = qw(manning_discharge chezy_discharge critical_slope - - friction_slope
    gvf_slope standard_step_depth direct_step_length - - - - - - - - - - - - - -
    rectangular_weir_discharge v_notch_weir_discharge broad_crested_weir_discharge
    rectangular_weir_head - - - - - profile_class standard_step_profile
    manning_roughness chezy_coefficient mean_boundary_shear_stress
    trapezoidal_weir_discharge trapezoidal_weir_head v_notch_weir_head);

my @section = qw(width bottom_width side_slope diameter kind);
my @culvert = qw(diameter span rise length n entrance_loss barrel);
my %counts;
my @classes = qw(Ok InvalidInput OutOfRange NoValue NoConvergence NullPointer Panic UnknownError);

# Given native Rust results from one run of fixture_results, when called through Perl,
# then two valid inputs per function and precision have exactly the Rust bits (f32 via pack f).
my $results = $ENV{RICEMATH_FLUID_CHANNEL_RESULTS} // "$Bin/../../target/perl/fixture_results.tsv";
open my $stream, '<', $results or croak "Cannot read $results: $OS_ERROR";
my @rows = <$stream>;
close $stream or croak "Cannot close results: $OS_ERROR";

sub replay_rows {
    for my $line (@rows) {
        chomp $line;
        my ( $tag, $precision, $id, $label, $args, $bits, $status, $field ) = split /\t/xms, $line;
        next if $tag ne 'R' || $id > $#names || $names[$id] eq '-';
        my $name = $names[$id] . ( $precision eq 'f32' ? '_f32' : q{} );
        next if !$status && ( $counts{$name} // 0 ) >= 2;
        my @args = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $args;
        my @call = @args;
        if ( $id < 23 || ( $id >= 32 && $id <= 36 ) ) {
            my %shape;
            @shape{@section} = splice @call, 0, scalar @section;
            unshift @call, \%shape;
        }
        if ( $id == 8 ) {
            my $steps = pop @call;
            my @pair  = splice @call, -2;
            push @call, \@pair, $steps;
        }
        my @depths;
        if ( $id == 33 ) {
            my %reach;
            @reach{qw(discharge n slope k g)} = splice @call, 1, 5;
            my $count    = splice @call, 2, 1;
            my @stations = splice @call, 2, $count;
            @depths = splice @call, 2;
            splice @call, 1, 0, \%reach;
            push @call, \@stations, \@depths;
        }
        my $value = eval { Math::RiceMath::FluidChannel->can($name)->(@call) };
        my $error = $EVAL_ERROR;

        if ($status) {
            my $class = "Math::RiceMath::FluidChannel::Error::$classes[$status & 255]";
            isa_ok( $error, [$class], "$name $label error" );
            is( $error->status, $status,                      'C status' );
            is( $error->field,  $field eq '-' ? q{} : $field, 'core field' );
            next;
        }
        ok( !$error, "$name $label succeeds" );
        my $format   = $precision eq 'f32' ? 'f' : 'd';
        my @expected = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $bits;
        my @actual   = $id == 33 ? @depths : ($value);
        is( [ map { unpack 'H*', pack $format, $_ } @actual ],
            [ map { unpack 'H*', pack $format, $_ } @expected ],
            'Rust bits'
        );
        $counts{$name}++;
    }

    return;
}
replay_rows();

# Given the public names, when enumerated, then both precisions are exported and documented.
open my $module, '<', "$Bin/../lib/Math/RiceMath/FluidChannel.pm" or croak $OS_ERROR;
my $source = do { local $INPUT_RECORD_SEPARATOR = undef; <$module> };
my ($pod) = $source =~ /__END__(.*)/xms;
close $module or croak $OS_ERROR;
my @expected;
for my $base ( grep { $_ ne '-' } @names ) {
    for my $suffix ( q{}, '_f32' ) {
        my $name = $base . $suffix;
        push @expected, $name;
        is( $counts{$name}, 2, "$name has two Rust comparisons" );
        like( $pod, qr/\b\Q$name\E\b/xms, "$name has POD" );
    }
}
for my $name (@Math::RiceMath::FluidChannel::EXPORT_OK) {
    like( $pod, qr/\b\Q$name\E\b/xms, "$name has POD" );
}

# Given each module, when gravity/depth is invalid, then its typed detail is preserved.
for my $case (
    [ 'friction_slope',             [ { width => 3 }, 1, 1, 0.013, 0 ],               'k', 4 ],
    [ 'standard_step_depth',        [ { width => 3 }, 1, 0.013, 0.001, 1, 0, 1, 10 ], 'g', 1 ],
    [ 'manning_discharge',          [ { width => 3 }, 1, 0.013, 0.001, 0 ],           'k', 4 ],
    [ 'rectangular_weir_discharge', [ 3, 1, 0.6, 0 ],                                 'g', 3 ],
    )
{
    my ( $name, $args, $field, $position ) = @{$case};
    my $error = dies( sub { Math::RiceMath::FluidChannel->can($name)->( @{$args} ) } );
    isa_ok( $error, ['Math::RiceMath::FluidChannel::Error::InvalidInput'], "$name class" );
    is( [ $error->kind, $error->kind_name, $error->field, $error->position, $error->status ],
        [ 1, 'invalid_input', $field, $position, 1 + 256 * ( $position + 1 ) ], 'detail' );
    is( $error->reason,
        $name eq 'flow_area' ? 'must be at least 0' : 'must be greater than 0',
        'reason preserved'
    );
    is( [ map { $error->$_ } qw(expected found index expected_value found_value) ],
        [ (undef) x 5 ],
        'unset numbers are absent'
    );
    like( "$error", qr/\Q$field\E/xms, 'message has field' );
}

done_testing();
1;
