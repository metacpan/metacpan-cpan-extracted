package main;    ## no critic (Modules::ProhibitExcessMainComplexity) -- Flat test script with one skip guard.
use strict;
use warnings;
use Test2::V0;
use Carp    qw(croak);
use FindBin qw($Bin);
use lib "$Bin/lib";
use NativeLib;
use Math::RiceMath::Diamond;

# Given no native library or no FFI::Platypus, the calls cannot run: skip with the reason.
my $why = NativeLib::skip_reason();
plan( skip_all => $why ) if $why;

plan( skip_all => 'fixture results required' )
    if !$ENV{RICEMATH_DIAMOND_RESULTS} && !-f 'target/perl/fixture_results.tsv';

# Rust bits generated once by wasm/examples/fixture_results.rs; two inputs per precision.

sub complex_list {
    my @v = @_;
    return [ map { [ $v[ 2 * $_ ], $v[ 2 * $_ + 1 ] ] } 0 .. @v / 2 - 1 ];
}

my %names = (
    4  => 'unitary_diamond_from_phases',
    5  => 'unitary_diamond_qubit',
    6  => 'unitary_discrimination_from_phases',
    7  => 'unitary_discrimination_qubit',
    19 => 'diamond_lower_at',
    20 => 'diamond_lower_product',
    21 => 'pauli_twirl',
    22 => 'average_gate_fidelity',
    28 => 'pauli_transfer_matrix',
    29 => 'process_fidelity',
    30 => 'unitarity',
    31 => 'unitary_diamond_copies_from_phases',
    32 => 'unitary_discrimination_copies_from_phases',
    33 => 'copies_for_perfect_discrimination',
    34 => 'pauli_channel_discrimination',
    35 => 'depolarizing_discrimination',
    36 => 'qubit_ptm_discrimination',
);

# Split the flat Rust argument list into the Perl arguments and the output arrays.
sub arguments {
    my ( $id, @v ) = @_;
    my @out;
    my @args;
    if    ( $id == 4 || $id == 33 ) { @args = ( [@v] ); }    ## no critic (ControlStructures::ProhibitCascadingIfElse) -- Decode the fixed native function numbers.
    elsif ( $id == 5 || $id == 7 ) {
        my @head  = $id == 7 ? splice( @v, 0, 1 ) : ();
        my $count = shift @v;
        my $u     = complex_list( splice @v, 0, 2 * $count );
        @args = ( @head, $u, complex_list(@v) );
    }
    elsif ( $id == 6 ) { @args = ( shift @v, [@v] ); }
    elsif ( $id == 19 || $id == 20 ) {
        my @sizes = splice @v, 0, 2;
        my $count = shift @v;
        my $j     = complex_list( splice @v, 0, 2 * $count );
        @args = ( @sizes, $j, complex_list(@v) );
    }
    elsif ( $id == 31 ) { my $copies = shift @v; @args = ( [@v], $copies ); }
    elsif ( $id == 32 ) {
        my ( $prior, $copies ) = splice @v, 0, 2;
        @args = ( $prior, [@v], $copies );
    }
    elsif ( $id == 34 ) {
        my ( $prior, $n, $count ) = splice @v, 0, 3;
        @args = ( $prior, $n, [ splice @v, 0, $count ], [@v] );
    }
    elsif ( $id == 35 ) { @args = @v; }
    elsif ( $id == 36 ) {
        my ( $prior, $count ) = splice @v, 0, 2;
        @args = ( $prior, [ splice @v, 0, $count ], [@v] );
    }
    else {
        my $size = shift @v;
        @args = ( $size, complex_list(@v) );
        my $room = $id == 21 ? 4**$size : $id == 28 ? 16**$size : 0;
        push @out,  [ (0) x ( $room > 256 ? 1 : $room ) ] if $room;
        push @args, @out;
    }
    return ( \@args, \@out );
}
my $results = $ENV{RICEMATH_DIAMOND_RESULTS} // 'target/perl/fixture_results.tsv';
open my $fh, '<', $results or croak "Rust results $results: $!";
my @lines = <$fh>;
close $fh;
my ( %seen, %error );
for my $line (@lines) {
    chomp $line;
    my ( $tag, $type, $id, $case, $input, $expected, $status, $field ) = split /\t/x, $line;
    next if $tag ne 'R' || !exists $names{$id};
    my @v = map { unpack 'd>', pack 'H*', $_ } split /,/x, $input;
    my ( $args, $outputs ) = arguments( $id, @v );
    my $name = $names{$id} . ( $type eq 'f32' ? '_f32' : q{} );
    if ($status) {
        $error{$id} //= [ $name, $args, $status, $field ] if $type eq 'f64';
        next;
    }
    next if ( $seen{"$type:$id"} // 0 ) >= 2;
    my $result = Math::RiceMath::Diamond->can($name)->( @{$args} );
    my @got    = @{$outputs}
        ? map {
        map { ref $_ ? @{$_} : $_ }
            @{$_}
        } @{$outputs}
        : ref $result ? @{$result}{qw(lower upper)}
        :               ($result);
    my @want   = map { unpack 'd>', pack 'H*', $_ } split /,/x, $expected;
    my $format = $type eq 'f32' ? 'f*' : 'd*';
    is( unpack( 'H*', pack( $format, @got ) ),
        unpack( 'H*', pack( $format, @want ) ),
        "$name $case Rust bits"
    );
    $seen{"$type:$id"}++;
}
for my $id ( sort { $a <=> $b } keys %names ) {
    for my $type (qw(f64 f32)) {
        is( $seen{"$type:$id"},
            { qubit_ptm_discrimination => match(qr/\A[1-9][0-9]*\z/x) }->{ $names{$id} } // 2,
            "$names{$id} $type input coverage"
        );
    }
}

# Given an error row of the Rust results, each module throws the C detail of that row.
for my $id (qw(21 5 7 19)) {
    my ( $name, $args, $status, $field ) = @{ $error{$id} // [] };
    ok( $name, "error row for $names{$id}" ) or next;
    my $error;
    eval { Math::RiceMath::Diamond->can($name)->( @{$args} ); 1 } or $error = $@;
    isa_ok( $error, ['Math::RiceMath::Diamond::Error::InvalidInput'] );
    is( [ $error->status, $error->field ], [ $status, $field ], "$name C detail" );
    ok( length $error->reason, "$name reason" );
}
open my $pod, '<', 'perl/lib/Math/RiceMath/Diamond.pm' or croak "POD: $!";
my $text = do { local $/ = undef; <$pod> };
close $pod;
$text =~ s/\A.*?__END__//sx;
for my $name (@Math::RiceMath::Diamond::EXPORT_OK) {
    like( $text, qr/\b\Q$name\E\b/x, "$name has POD" );
}
done_testing;
1;
