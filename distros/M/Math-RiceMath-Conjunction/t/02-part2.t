package main;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin                     qw($Bin);
use Carp                        qw(croak);
use Math::RiceMath::Conjunction ();

sub check_repository {
    plan skip_all => 'repository fixture results required'
        if !-e File::Spec->catfile( $Bin, '..', '..', '.git' )
        && !$ENV{RICEMATH_CONJUNCTION_RESULTS};
    return;
}
check_repository();

# Given a missing override, When loading, Then both search places are named.
{
    local $ENV{RICEMATH_CONJUNCTION_LIB} = __FILE__ . '.missing';
    my $error = dies { Math::RiceMath::Conjunction::FFI::library() };
    isa_ok( $error, 'Math::RiceMath::Conjunction::Error::LibraryNotFound' );
    like( "$error", qr/\Q$ENV{RICEMATH_CONJUNCTION_LIB}\E/xms,          'override in message' );
    like( "$error", qr{target/release/libricemath_conjunction_capi}xms, 'default in message' );
}

# Given numeric validity bits, When constructing an error, Then only marked numbers survive.
sub check_numeric_flags {
    for my $bit ( 0, 1, 2, 4, 8, 16, 31 ) {
        my $detail = Math::RiceMath::Conjunction::FFI::Detail->new(
            code           => 513,
            set            => $bit,
            expected       => 7,
            found          => 8,
            index          => 9,
            expected_value => 0.5,
            found_value    => 0.25,
            field          => 'r',
            reason         => 'invalid'
        );
        my $error = dies { Math::RiceMath::Conjunction::Error->from_detail($detail) };
        is( [   $error->expected,       $error->found, $error->index,
                $error->expected_value, $error->found_value
            ],
            [   map { $bit & $_->[0] ? $_->[1] : undef }
                    ( [ 1, 7 ], [ 2, 8 ], [ 4, 9 ], [ 8, 0.5 ], [ 16, 0.25 ] )
            ],
            'numeric validity bits'
        );
    }

    return;
}
check_numeric_flags();

# Given the gate's Rust-core run, When Perl replays it, Then every result has identical bits.
# References come from one native Rust fixture_results run, never typed fixture values.
my @names = qw(closest_approach encounter_frame rtn_frame cov_rtn_to_inertial
    cov_inertial_to_rtn encounter_plane principal_2d mahalanobis_2d pc_small_radius
    normal_interval normal_centred pc_foster pc_chan pc_equal_area_square pc_max_small_radius
    apsis_gap encounter_duration pc_orientation_bounds pc_max_major_axis pc_max_orientation_scale
    pc_small_radius_scaled pc_dilution_scales normal_upper_tail normal_upper_quantile normal_quantile);
my %part2 = map { $_ => 1 } qw(principal_2d mahalanobis_2d pc_small_radius
    pc_max_small_radius pc_orientation_bounds pc_max_major_axis pc_max_orientation_scale
    pc_small_radius_scaled pc_dilution_scales pc_chan normal_interval normal_centred
    normal_upper_tail normal_upper_quantile normal_quantile);
@names = map { $part2{$_} ? $_ : q{} } @names;
my %fields = (
    principal_2d => [qw(var_major var_minor angle)],
    map { $_ => [qw(pc k)] } qw(pc_max_small_radius pc_max_major_axis pc_max_orientation_scale)
);
$fields{$_} = [qw(lo hi)] for qw(pc_orientation_bounds pc_dilution_scales);
my $path = $ENV{RICEMATH_CONJUNCTION_RESULTS} // 'target/perl/fixture_results.tsv';
open my $fh, '<', $path or croak "Cannot open Rust results: $!";
my @lines = <$fh>;
close $fh or croak "Cannot close Rust results: $!";
my %seen;

while ( my $line = shift @lines ) {
    next if $line !~ /\AR\t/xms;
    chomp $line;
    my ( undef, $precision, $id, $case, $input, $output, $status, $field ) = split /\t/xms, $line;
    my $name = $names[$id] // q{};
    my $sub  = $name . ( $precision eq 'f32' ? '_f32' : q{} );
    my $call = Math::RiceMath::Conjunction->can($sub);
    next if !$call;
    my @args = map { unpack 'd>', pack 'H*', $_ } split /\s+/xms, $input;

    if ( $name =~ /\A(?:pc_|mahalanobis)/xms ) {
        my %e;
        @e{qw(xm zm sxx sxz szz)} = splice @args, 0, 5;
        unshift @args, \%e;
    }
    my $value;
    my $ok    = eval { $value = $call->(@args); 1 };
    my $error = $@;
    if ($status) {
        ok( !$ok, "$sub $case rejects invalid input" );
        my @classes
            = qw(UnknownError InvalidInput NoValue NoConvergence NullPointer Panic UnknownError);
        isa_ok( $error, 'Math::RiceMath::Conjunction::Error::' . $classes[ $status % 256 ] );
        is( $error->status, $status,                      'full C status' );
        is( $error->kind,   $status % 256,                'C kind' );
        is( $error->field,  $field eq '-' ? q{} : $field, 'core field' );
        next;
    }
    ok( $ok, "$sub $case succeeds" ) or diag "$error";
    my @values   = ref $value ? @{$value}{ @{ $fields{$name} } } : ($value);
    my @expected = map { unpack 'd>', pack 'H*', $_ } split /\s+/xms, $output;
    my $format   = $precision eq 'f32' ? 'f' : 'd';
    is( [ map { unpack 'H*', pack $format, $_ } @values ],
        [ map { unpack 'H*', pack $format, $_ } @expected ],
        "$sub Rust bits"
    );
    $seen{$sub}{$input} = 1;
}
open my $pod_fh, '<', File::Spec->catfile( $Bin, '..', 'lib', 'Math', 'RiceMath', 'Conjunction.pm' )
    or croak "Cannot open POD: $!";
my $pod = do { local $/ = undef; <$pod_fh> };
$pod =~ s/\A.*?__END__//xms;
close $pod_fh or croak "Cannot close POD: $!";
is( scalar @Math::RiceMath::Conjunction::EXPORT_OK, 60, 'all sixty names exported' );
for my $name ( grep { my $base = $_; $base =~ s/_f32\z//xms; $part2{$base} }
    @Math::RiceMath::Conjunction::EXPORT_OK )
{
    cmp_ok( scalar keys %{ $seen{$name} // {} }, '>=', 2, "$name has two distinct valid inputs" );
    like( $pod, qr/\b\Q$name\E\b/xms, "$name has POD" );
}

# Given one error per module, When called, Then its class and C detail survive.
for my $case (
    [ principal_2d        => [ -1, 0, 1 ], 'sxx', 0 ],
    [ pc_max_small_radius => [ { xm => 1, zm => 0, sxx => 1, sxz => 0, szz => 1 }, 0 ], 'r', 1 ],
    [ pc_chan             => [ { xm => 1, zm => 0, sxx => 1, sxz => 0, szz => 1 }, 0 ], 'r', 1 ],
    [ normal_centred      => [ 0, -1 ], 'half', 1 ]
    )
{
    my ( $name, $args, $field, $position ) = @{$case};
    my $call  = Math::RiceMath::Conjunction->can($name);
    my $error = dies { $call->( @{$args} ) };
    isa_ok( $error, 'Math::RiceMath::Conjunction::Error::InvalidInput' );
    is( [ $error->kind_name, $error->field, $error->position, $error->reason ],
        [     'invalid_input', $field, $position, $field ne 'r'
            ? 'must be finite and at least 0'
            : 'must be finite and greater than 0'
        ],
        'C detail fields'
    );
    like( "$error", qr/\Q$field\E/xms, 'message names field' );
    ok( !defined $error->expected, 'unset numeric field absent' );
}
done_testing;
1;
