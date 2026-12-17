package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin                              ();
use Math::RiceMath::FluidFittings        ();
use Math::RiceMath::FluidFittings::FFI   ();
use Math::RiceMath::FluidFittings::Error ();

plan skip_all => 'repository checkout required for replay results'
    if !defined $ENV{RICEMATH_FLUID_FITTINGS_RESULTS}
    && !-e "$FindBin::Bin/../../.git";

my @names = qw(change_k_basis pressure_drop k_from_pressure_drop entrance_sharp exit_normal
    entrance_rounded entrance_angled entrance_beveled entrance_distance contraction_sudden
    contraction_rounded contraction_conical diffuser_conical bend_rounded bend_miter
    contraction_beveled diffuser_curved diffuser_pipe_reducer entrance_beveled_orifice);
my @ids = ( 6 .. 8, 10 .. 21, 32 .. 35 );
my %names;
@names{@ids} = @names;
my %exported = map { $_ => 1 } @Math::RiceMath::FluidFittings::EXPORT_OK;
is( [ grep { !$exported{$_} } map { ( $_, "${_}_f32" ) } @names ],
    [], 'every part 2 function is public' );
my $text = do { local ( @ARGV, $/ ) = "$FindBin::Bin/../lib/Math/RiceMath/FluidFittings.pm"; <> };

for my $name (@Math::RiceMath::FluidFittings::EXPORT_OK) {
    like( $text, qr/^=head2 [^\n]* \b\Q$name\E\b/xm, "$name has POD" );
}

{
    local $ENV{RICEMATH_FLUIDFITTINGS_LIB} = "$FindBin::Bin/no-such-library";
    my $missing = dies { Math::RiceMath::FluidFittings::entrance_sharp() };
    isa_ok( $missing, ['Math::RiceMath::FluidFittings::Error::LibraryNotFound'] );
    like( "$missing", qr/no-such-library/xms, 'missing explicit path' );
    like(
        "$missing",
        qr{github[.]com/ricemath/ricemath-fluid-fittings/releases}xms,
        'missing message names prebuilt archives'
    );
}

# Rust bits come from one run of wasm/examples/fixture_results.rs by the gate.
# Its native calls dispatch directly to the Rust core, independently of this binding.
my @rows = do { local @ARGV = $ENV{RICEMATH_FLUID_FITTINGS_RESULTS} // croak 'no results'; <> };
my %seen;
for my $line (@rows) {
    chomp $line;
    my ( $tag, $type, $id, $case, $args, $bits, $status, $field ) = split /\t/xms, $line;
    next if $tag ne 'R' || !exists $names{$id} || $status;
    my $name = $names{$id} . ( $type eq 'f32' ? '_f32' : q{} );
    next if ( $seen{$name} // 0 ) >= 2;
    my @args = $args eq '-' ? () : map { unpack 'd>', pack 'H*', $_ } split /,/xms, $args;
    my $fn   = Math::RiceMath::FluidFittings->can($name);
    ok( $fn, "$name exists" ) or next;
    my $got    = $fn->(@args);
    my $want   = unpack 'd>', pack 'H*', $bits;
    my $format = $type eq 'f32' ? 'f' : 'd';
    is( pack( $format, $got ), pack( $format, $want ), "$name $case Rust bits" );
    $seen{$name}++;
}
for my $name ( grep { $exported{$_} } map { ( $_, "${_}_f32" ) } @names ) {
    ok( ( $seen{$name} // 0 ) >= ( $name =~ /(?:entrance_sharp|exit_normal)/xms ? 1 : 2 ),
        "$name has native coverage" );
}
for my $case (
    [ 'change_k_basis',     [ -1, 1, 2 ],       'k1' ],
    [ 'bend_rounded',       [ 0, 1, 30, 0.02 ], 'd' ],
    [ 'contraction_sudden', [ 0, 1 ],           'd1' ],
    [ 'diffuser_conical',   [ 0, 1, 30, 0.02 ], 'd1' ],
    [ 'entrance_rounded',   [ 0, 1 ],           'd' ]
    )
{
    my ( $name, $args, $field ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $fn    = Math::RiceMath::FluidFittings->can( $name . $suffix );
        my $error = dies { $fn->( @{$args} ) };
        isa_ok( $error, ['Math::RiceMath::FluidFittings::Error::InvalidInput'] );
        is( [ $error->status, $error->kind, $error->kind_name, $error->position, $error->field ],
            [ 257,            1,            'invalid_input',   0,                $field ],
            "$name detail fields"
        );
        like( $error->reason, qr/must \s be \s finite/xms, 'C reason' );
        like( "$error",       qr/\Q$field\E/xms,           'message includes field' );
        is( $error->expected, undef, 'unset number is absent' );
    }
}
my $detail = Math::RiceMath::FluidFittings::FFI::Detail->new;
is( $detail->size, 208, 'C detail size' );
$detail->set(31);
$detail->expected(7);
$detail->found(9);
$detail->index(3);
$detail->expected_value(1.25);
$detail->found_value(2.5);
my $error = dies { Math::RiceMath::FluidFittings::Error->throw( 2, $detail ) };
isa_ok( $error, ['Math::RiceMath::FluidFittings::Error::NoValue'] );
is( [ $error->expected, $error->found, $error->index, $error->expected_value, $error->found_value ],
    [ 7,                9,             3,             1.25,                   2.5 ],
    'set bits expose numbers'
);
is( $error->position, undef, 'no named argument' );
my @classes = qw(InvalidInput NoValue NoConvergence NullPointer Panic UnknownError);

for my $i ( 0 .. $#classes ) {
    my $fault = dies { Math::RiceMath::FluidFittings::Error->throw( $i + 1, $detail ) };
    isa_ok( $fault, [ 'Math::RiceMath::FluidFittings::Error::' . $classes[$i] ] );
}
my $argument_error = dies { Math::RiceMath::FluidFittings::pressure_drop( 1, 0, 2 ) };
is( [ $argument_error->status, $argument_error->position, $argument_error->field ],
    [ 513,                     1,                         'rho' ],
    'second argument position'
);
is( $error->expected, 7, 'later calls preserve prior error detail' );
done_testing;
1;
