package main;
use strict;
use warnings;
use Test2::V0;
use FindBin ();
use lib "$FindBin::Bin/lib";
use Replay ();

plan skip_all => 'repository checkout required for replay results'
    if !defined $ENV{RICEMATH_FLUID_FITTINGS_RESULTS}
    && !-e "$FindBin::Bin/../../.git";

# Given native rows, when replayed, then status, result bits, and field match.
my ( $rows,        $declared ) = Replay::read_rows();
my ( $differences, %seen )     = (0);
for my $row ( @{$rows} ) {
    $seen{ $row->{precision} }{ $row->{name} }++;
    my $difference = Replay::compare_call($row);
    next if !defined $difference;
    $differences++;
    note $difference if $differences <= 10;
}
note scalar( @{$rows} ) . " replayed lines; $differences differences";
is( $differences, 0, 'every R line has equal status, bits, and detail field' );

# Given the file, when counted, then END and coverage agree in both precisions.
is( scalar @{$rows}, $declared, 'R count equals END' );
ok( $declared > 0, 'the replay is not empty' );
my @names = Replay::function_names();
for my $precision (qw(f64 f32)) {
    is( [ sort keys %{ $seen{$precision} // {} } ],
        [ sort @names ],
        "$precision covers every function"
    );
}
is( [ sort @Math::RiceMath::FluidFittings::EXPORT_OK ],
    [ sort map { ( $_, "${_}_f32" ) } @names ],
    'table covers every public function'
);

# Given no variable, when loading, then the failure names the variable.
{
    local $ENV{RICEMATH_FLUID_FITTINGS_RESULTS} = undef;
    like(
        dies { Replay::read_rows() },
        qr/RICEMATH_FLUID_FITTINGS_RESULTS/xms,
        'missing input fails with the variable name'
    );
}

# Mutate generated expectations to prove that each comparison can fail.
for my $precision (qw(f64 f32)) {
    my ($success) = grep { $_->{precision} eq $precision && !$_->{status} } @{$rows};
    my ($fault)   = grep { $_->{precision} eq $precision && $_->{detail} ne '-' } @{$rows};
    ok( $success && $fault, "$precision has success and named error rows" ) or next;
    my %bits = %{$success};
    $bits{results} =~ s/([0-9a-f])\z/$1 eq '0' ? '1' : '0'/exms;
    ok( defined Replay::compare_call( \%bits ), "$precision detects changed bits" );
    ok( defined Replay::compare_call( { %{$fault}, status => $fault->{status} + 1 } ),
        "$precision detects changed status" );
    ok( defined Replay::compare_call( { %{$fault}, detail => "$fault->{detail}_changed" } ),
        "$precision detects changed detail" );
    my $value = Replay::from_bits( $success->{results} );
    is( Replay::to_bits($value), $success->{results}, "$precision bit round trip" );

    if ( $precision eq 'f32' ) {
        is( Replay::to_bits( Replay::from_f32_bits( Replay::to_f32_bits($value) ) ),
            $success->{results}, 'f32 bits widen exactly as Rust' );
    }
}

for my $line ( q{}, "R\tf16\t0\tx\t-\t-\t0\t-", "R\tf64\t999\tx\t-\t-\t0\t-",
    "R\tf64\t0\tx\tbad\t-\t0\t-" )
{
    ok( dies { Replay::decode_line($line) }, 'malformed replay row is rejected' );
}
done_testing;
1;
