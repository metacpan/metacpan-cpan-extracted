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
my @names = qw(- - - normal_depth chezy_normal_depth - - - -
    culvert_full_flow_loss culvert_outlet_control_headwater flow_area wetted_perimeter
    top_width hydraulic_radius centroid_depth froude_number critical_depth
    specific_energy alternate_depth specific_force sequent_depth jump_head_loss - - - -
    culvert_full_flow_discharge culvert_outlet_control_discharge minimum_specific_energy
    energy_discharge max_discharge_at_energy);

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
        my @args   = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $args;
        my @fields = $name =~ /\Aculvert_/xms ? @culvert : @section;
        my %shape;
        @shape{@fields} = splice @args, 0, scalar @fields;
        my $value = eval { Math::RiceMath::FluidChannel->can($name)->( \%shape, @args ) };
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
        my $expected = unpack 'd>', pack 'H*', $bits;
        is( unpack( 'H*', pack $format, $value ),
            unpack( 'H*', pack $format, $expected ),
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
is( [   sort grep {
            my $name = $_;
            grep { $_ eq $name } @expected
        } @Math::RiceMath::FluidChannel::EXPORT_OK
    ],
    [ sort @expected ],
    'all 42 part 2 exports'
);

# Given each module, when gravity/depth is invalid, then its typed detail is preserved.
for my $case (
    [ 'flow_area',              [ { kind => 0, width => 3 }, -1 ],                 'depth',  1 ],
    [ 'critical_depth',         [ { kind => 0, width => 3 }, 1, 0 ],               'g',      2 ],
    [ 'specific_energy',        [ { kind => 0, width => 3 }, 1, 1, 0 ],            'g',      3 ],
    [ 'specific_force',         [ { kind => 0, width => 3 }, 1, 1, 0 ],            'g',      3 ],
    [ 'normal_depth',           [ { kind => 0, width => 3 }, 1, 0.013, 0.001, 0 ], 'k',      4 ],
    [ 'culvert_full_flow_loss', [ { diameter => 1, length => 1, n => 0.01 }, 1, 1, 0 ], 'g', 3 ],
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

# Given an explicit missing library, when resolved, then a typed error names both places.
{
    local $ENV{RICEMATH_FLUID_CHANNEL_LIB} = "$Bin/does-not-exist";
    my $error = dies( sub { Math::RiceMath::FluidChannel::FFI::library_path() } );
    isa_ok( $error, ['Math::RiceMath::FluidChannel::Error::LibraryNotFound'], 'missing library' );
    like( "$error", qr/does-not-exist.*target\/release/xms, 'both paths' );
}

# Given malformed calls, when invoked, then argument checks stop before the C boundary.
sub check_malformed_calls {
    for my $args ( [], [ undef, 1 ], [ {}, 1, 2 ] ) {
        ok( dies( sub { Math::RiceMath::FluidChannel->can('flow_area')->( @{$args} ) } ),
            'bad arguments' );
    }
    return;
}
check_malformed_calls();

# Given a caught error, when a later call succeeds, then its detail remains unchanged.
my $saved = dies( sub { Math::RiceMath::FluidChannel::flow_area( { width => -1 }, 1 ) } );
Math::RiceMath::FluidChannel::flow_area( { width => 3 }, 1 );
is( [ $saved->field, $saved->reason,       $saved->position ],
    [ 'width',       'must be at least 0', 0 ],
    'earlier detail survives success'
);

# Given C number validity bits, when decoded, then only marked fields are exposed.
sub check_number_bits {
    my $detail = Math::RiceMath::FluidChannel::FFI::Detail->new( code => 7, set => 21 );
    my $number = 11;
    for my $field (qw(expected found index expected_value found_value)) {
        $detail->$field( $number++ );
    }
    my $number_error = dies( sub { Math::RiceMath::FluidChannel::Error->from_detail($detail) } );
    isa_ok( $number_error, ['Math::RiceMath::FluidChannel::Error::UnknownError'], 'kind class' );
    is( [ map { $number_error->$_ } qw(expected found index expected_value found_value position) ],
        [ 11, undef, 13, undef, 15, undef ],
        'set mask and absent position'
    );
    return;
}
check_number_bits();
done_testing();
1;
