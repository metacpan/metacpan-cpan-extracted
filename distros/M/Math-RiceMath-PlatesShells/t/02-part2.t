#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Carp    qw(croak);
use English qw(-no_match_vars);
use File::Spec;
use FindBin qw($Bin);
require Test2::V0;
Test2::V0->import();
plan( skip_all => 'repository checkout or RICEMATH_PLATES_SHELLS_RESULTS required' )
    if !-e File::Spec->catdir( $Bin, '..', '..', '.git' )
    && !defined $ENV{RICEMATH_PLATES_SHELLS_RESULTS};
require Math::RiceMath::PlatesShells;
require Math::RiceMath::PlatesShells::FFI;

# Given a missing override, when loading, then report the selected and default paths.
{
    local $ENV{RICEMATH_PLATES_SHELLS_LIB} = "$Bin/no-library";
    my $error = dies( sub { Math::RiceMath::PlatesShells::FFI::library() } );
    isa_ok( $error, ['Math::RiceMath::PlatesShells::Error::LibraryNotFound'] );
    like( "$error", qr/RICEMATH_PLATES_SHELLS_LIB=.*no-library/xms,
        'Invalid override is reported' );
}

# Given presence bits, when decoding, then expose only marked numeric details.
my @numeric = qw(expected found index expected_value found_value);
for my $kind ( 0 .. 4 ) {
    my %values;
    @values{@numeric} = ( 2 .. 6 );
    my $detail = Math::RiceMath::PlatesShells::FFI::Detail->new(
        { %values, code => 256 + $kind, set => 31 } );
    my $error   = Math::RiceMath::PlatesShells::Error->from_detail($detail);
    my @classes = qw(Ok InvalidInput NullPointer Panic UnknownError);
    isa_ok( $error, [ 'Math::RiceMath::PlatesShells::Error::' . $classes[$kind] ] );
    is( [ map { $error->$_() } @numeric ], [ 2 .. 6 ], 'Marked numeric fields preserved' );
    $detail->set(0);
    $error = Math::RiceMath::PlatesShells::Error->from_detail($detail);
    is( [ map { $error->$_() } @numeric ], [ (undef) x 5 ], 'Unmarked numeric fields omitted' );
}
my @names = qw(circular_uniform annular_uniform annular_inner_load circular_point circular_patch
    cylinder_edge spherical_dome_weight spherical_dome_snow conical_roof_weight);
my %wanted = map { $_ => 1 } @names;
my %seen;
my %errors;

# Given native inputs, when called through Perl, then bits equal one Rust core run
# from wasm/examples/fixture_results.rs (the gate supplies its output, including f32).
my $results = $ENV{RICEMATH_PLATES_SHELLS_RESULTS} // "$Bin/../../target/perl/fixture_results.tsv";
open my $rows, '<', $results or croak "Cannot open $results: $OS_ERROR";
my @rows = <$rows>;
close $rows or croak "Cannot close results: $OS_ERROR";

sub replay {
    my ($line) = @_;
    chomp $line;
    my ( $tag, $precision, $number, $label, $input, $output, $status, $field ) = split /\t/xms,
        $line;
    return if $tag ne 'R';
    my ($name) = split m{/}xms, $label;
    return if !$wanted{$name};
    my $key = "$precision/$name";
    return if $status  && $errors{$key};
    return if !$status && keys %{ $seen{$key} // {} } >= 2;
    return if !$status && $seen{$key}{$input}++;
    my @args = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $input;

    if ( $name =~ /\A(?:circular|annular|cylinder_edge)/xms ) {
        my @plate = splice @args, 0, 3;
        unshift @args, { e => $plate[0], h => $plate[1], nu => $plate[2] };
    }
    if ( $name eq 'cylinder_edge' ) {
        my @loads = splice @args, 2, 2;
        splice @args, 2, 0, \@loads;
    }
    my $sub = Math::RiceMath::PlatesShells->can( $name . ( $precision eq 'f32' ? '_f32' : q{} ) );
    ok( $sub, "$key is available" );
    return if !$sub;
    if ($status) {
        my $error = dies( sub { $sub->(@args) } );
        isa_ok( $error, ['Math::RiceMath::PlatesShells::Error::InvalidInput'] );
        is( [ $error->status, $error->kind, $error->kind_name, $error->field, $error->position ],
            [ $status,        1,            'invalid_input',   $field, int( $status / 256 ) - 1 ],
            "$key detail"
        );
        my $reason
            = $field eq 'b'           ? 'must be finite and in (0, a)'
            : $field =~ /\A[gs]\z/xms ? 'must be finite'
            :                           'must be finite and greater than 0';
        is( $error->reason, $reason, "$key C reason" );
        like( "$error", qr/\Q$field\E/xms, "$key message" );
        is( $error->expected, undef, "$key unset numeric detail" );
        $errors{$key}++;
        return;
    }
    my $out = $sub->(@args);
    my @fields
        = $name eq 'cylinder_edge'    ? qw(w slope mx qx)
        : $name =~ /(?:dome|roof)/xms ? qw(n_meridian n_hoop)
        :                               qw(w slope mr mt shear);
    is( [ sort keys %{$out} ], [ sort @fields ], "$key fields" );
    my @expected = map { unpack 'd>', pack 'H*', $_ } split /,/xms, $output;
    my $format   = $precision eq 'f32' ? 'f' : 'd';
    is( [ map { unpack 'H*', pack $format, $out->{$_} } @fields ],
        [ map { unpack 'H*', pack $format, $_ } @expected ],
        "$key Rust bits"
    );
    return;
}
replay($_) for @rows;
for my $name (@names) {
    for my $precision (qw(f64 f32)) {
        is( scalar keys %{ $seen{"$precision/$name"} }, 2, "$precision/$name two distinct inputs" );
        ok( $errors{"$precision/$name"}, "$precision/$name invalid input covered" );
    }
}
open my $pod, '<', "$Bin/../lib/Math/RiceMath/PlatesShells.pm" or croak $OS_ERROR;
local $INPUT_RECORD_SEPARATOR = undef;
my $text = <$pod>;
close $pod or croak $OS_ERROR;
is( scalar @Math::RiceMath::PlatesShells::EXPORT_OK, 38, 'All precision variants exported' );
for my $name (@Math::RiceMath::PlatesShells::EXPORT_OK) {
    like( $text, qr/^=head2 [^\n]* \b\Q$name\E\b/xms, "$name has POD" );
}
done_testing();
