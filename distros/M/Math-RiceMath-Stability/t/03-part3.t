package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin                   qw($Bin);
use autodie                   qw(open close);
use Math::RiceMath::Stability ();

sub needs_repository { return !defined $ENV{RICEMATH_STABILITY_RESULTS} && !-e "$Bin/../../.git"; }
plan skip_all => 'repository results required' if needs_repository();

my @names = qw(johnson_transition johnson_stress rankine_stress tangent_modulus
    tangent_modulus_stress ltb_moment ltb_length ltb_moment_monosymmetric
    plate_k_compression plate_k_biaxial plate_critical_stress plate_k_compression_clamped
    plate_k_compression_free_edge torsional_load flexural_torsional_symmetric
    flexural_torsional_load);
my @exports = map { ( $_, "${_}_f32" ) } @names;
is( scalar @Math::RiceMath::Stability::EXPORT_OK, 80, 'all 80 exports' );
for my $name (@exports) {
    ok( scalar( grep { $_ eq $name } @Math::RiceMath::Stability::EXPORT_OK ),
        "$name is exportable" );
}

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
    next if $tag ne 'R' || $id < 24 || $id >= 24 + @names;
    my $name = $names[ $id - 24 ] . ( $precision eq 'f32' ? '_f32' : q{} );
    my $fn   = Math::RiceMath::Stability->can($name);
    ok( $fn, "$name exists" );
    next if !$fn;
    my @args = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $args;
    my ( $value, $error );
    eval { $value = $fn->(@args); 1 } or $error = $@;

    if ($status) {
        my %classes = ( 1 => 'InvalidInput', 2 => 'NotFinite', 3 => 'NotConverged' );
        my $class   = $classes{ $status % 256 };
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

# Given invalid inputs in each new module, when called in either precision,
# then the exception owns all C detail fields even after a successful call.
for my $case (
    [ johnson_transition           => [ 250, -1 ],                    'e',     1 ],
    [ ltb_length                   => [ 200000, 77000, 1, 1, 0, -1 ], 'm',     5 ],
    [ plate_k_biaxial              => [ -1, 0 ],                      'alpha', 0 ],
    [ flexural_torsional_symmetric => [ 1, -1, 1 ],                   'pz',    1 ]
    )
{
    my ( $name, $args, $field, $position ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $fn = Math::RiceMath::Stability->can( $name . $suffix );
        next if !$fn;
        my $error = dies { $fn->( @{$args} ) };
        isa_ok( $error, ['Math::RiceMath::Stability::Error::InvalidInput'] );
        Math::RiceMath::Stability::euler_load( 1, 1, 1 );
        is( $error->status,    1 + 256 * ( $position + 1 ),         "$name status" );
        is( $error->kind,      1,                                   "$name kind" );
        is( $error->kind_name, 'invalid_input',                     "$name kind name" );
        is( $error->position,  $position,                           "$name position" );
        is( $error->field,     $field,                              "$name field" );
        is( $error->reason,    'must be finite and greater than 0', "$name reason" );
        is( [ map { $error->$_() } qw(expected found index expected_value found_value) ],
            [ (undef) x 5 ],
            "$name unset numeric fields"
        );
    }
}

# Given exported names, when POD is inspected, then each has an entry.
open my $module, '<', File::Spec->catfile( $Bin, qw(.. lib Math RiceMath Stability.pm) );
my $pod = do { local $/ = undef; <$module> };
close $module;
for my $name (@Math::RiceMath::Stability::EXPORT_OK) {
    like( $pod, qr/^=head2[ ]\Q$name\E\s*$/xms, "$name POD" );
}

done_testing;
1;
