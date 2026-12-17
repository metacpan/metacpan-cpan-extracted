package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin                   qw($Bin);
use autodie                   qw(open close);
use Math::RiceMath::Stability ();

plan skip_all => 'repository results required'
    if !-e "$Bin/../../.git" && !defined $ENV{RICEMATH_STABILITY_RESULTS};

my @names = qw(euler_load stepped_column_factor euler_load_foundation euler_stress
    euler_slenderness secant_max_stress secant_yield_stress secant_max_stress_unequal
    secant_yield_stress_unequal k_braced k_sway g_for_k_braced g_for_k_sway
    stability_functions amplification_uniform_load amplification_point_load
    amplification_end_moments amplification_fixed_uniform_end amplification_fixed_uniform_mid
    amplification_fixed_point_load deflection_amplification_uniform_load
    deflection_amplification_point_load deflection_amplification_fixed_uniform_load
    deflection_amplification_fixed_point_load);
my @exports = map { ( $_, "${_}_f32" ) } @names;

# Given later binding modules, when exports grow, then all part-2 names remain.
my %part2 = map { $_ => 1 } @exports;
is( [ sort grep { $part2{$_} } @Math::RiceMath::Stability::EXPORT_OK ],
    [ sort @exports ],
    'all 48 part-2 exports'
);

# Given gate reference output from one native Rust core run, when replayed,
# then every result has identical bits (f32 rounded via pack f).
my $results = $ENV{RICEMATH_STABILITY_RESULTS}
    // File::Spec->catfile( $Bin, qw(.. .. target perl fixture_results.tsv) );
open my $input, '<', $results;
my @reference = <$input>;
close $input;
my %seen;
for my $line (@reference) {
    chomp $line;
    my ( $tag, $precision, $id, $label, $args, $bits, $status, $field ) = split /\t/xms, $line;
    next if $tag ne 'R' || $id >= @names;
    my $name = $names[$id] . ( $precision eq 'f32' ? '_f32' : q{} );
    my $fn   = Math::RiceMath::Stability->can($name);
    ok( $fn, "$name exists" );
    next if !$fn;
    my @args = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $args;
    my ( $value, $error );
    eval { $value = $fn->(@args); 1 } or $error = $@;

    if ($status) {
        my $class = ( $status % 256 == 1 ) ? 'InvalidInput' : 'NotFinite';
        isa_ok( $error, ["Math::RiceMath::Stability::Error::$class"] );
        is( $error->status, 0 + $status,                  "$label status" );
        is( $error->field,  $field eq '-' ? q{} : $field, "$label field" );
        next;
    }
    ok( !$error, "$label succeeds" ) or next;
    my @values = ref $value          ? @{$value}{qw(k m)} : ($value);
    my $format = $precision eq 'f32' ? 'f'                : 'd';
    is( [ map { unpack 'H*', pack $format, $_ } @values ],
        [   map { unpack 'H*', pack $format, unpack 'd>', pack 'H*', $_ }
                split /,/xms, $bits
        ],
        "$name $label Rust bits"
    );
    $seen{$name}{$args} = 1;
}
for my $name (@exports) {
    cmp_ok( scalar keys %{ $seen{$name} // {} }, '>=', 2, "$name two distinct inputs" );
}

# Given invalid inputs in each module, when called, then details survive later calls.
for my $case (
    [ euler_load               => [ -1, 1, 1 ],    'e',  0 ],
    [ secant_max_stress        => [ 1, -1, 1, 0 ], 'e',  1 ],
    [ k_braced                 => [ -1, 1 ],       'ga', 0 ],
    [ amplification_point_load => [-1],            'p',  0 ]
    )
{
    my ( $name, $args, $field, $position ) = @{$case};
    my $fn    = Math::RiceMath::Stability->can($name);
    my $error = dies { $fn->( @{$args} ) };
    isa_ok( $error, ['Math::RiceMath::Stability::Error::InvalidInput'] );
    Math::RiceMath::Stability::euler_load( 1, 1, 1 );
    is( $error->kind,      1,               "$name kind" );
    is( $error->kind_name, 'invalid_input', "$name kind name" );
    is( $error->position,  $position,       "$name position" );
    is( $error->field,     $field,          "$name field" );
    like( $error->reason, qr/must[ ]be[ ]finite/xms, "$name reason" );
    ok( !defined $error->expected, "$name unset numeric field" );
    like( "$error", qr/\Q$field\E/xms, "$name string message" );
}

# Given exported names, when POD is inspected, then each has an entry.
open my $module, '<', File::Spec->catfile( $Bin, qw(.. lib Math RiceMath Stability.pm) );
my $pod = do { local $/ = undef; <$module> };
close $module;
for my $name (@exports) {
    like( $pod, qr/^=head2[ ]\Q$name\E\s*$/xms, "$name POD" );
}

# Given the ABI record, when numeric flags are decoded, then only marked values exist.
is( length ${ Math::RiceMath::Stability::FFI::Detail->new }, 208, 'C record size' );
my $detail = Math::RiceMath::Stability::FFI::Detail->new(
    set            => 31,
    expected       => 7,
    found          => 8,
    index          => 9,
    expected_value => 1.5,
    found_value    => 2.5
);
my $numeric = dies { Math::RiceMath::Stability::FFI::failure( 3, $detail ) };
isa_ok( $numeric, ['Math::RiceMath::Stability::Error::NotConverged'] );
is( [ map { $numeric->$_() } qw(expected found index expected_value found_value) ],
    [ 7, 8, 9, 1.5, 2.5 ],
    'all numeric flags'
);
ok( !defined $numeric->position, 'no argument position' );

# Given a missing override, when resolved, then the typed error names both paths.
{
    local $ENV{RICEMATH_STABILITY_LIB} = File::Spec->catfile( $Bin, 'absent-library' );
    my $error = dies { Math::RiceMath::Stability::FFI::library() };
    isa_ok( $error, ['Math::RiceMath::Stability::Error::LibraryNotFound'] );
    like( "$error", qr/RICEMATH_STABILITY_LIB.*absent-library/xms, 'explicit library location' );
}
done_testing;
1;
