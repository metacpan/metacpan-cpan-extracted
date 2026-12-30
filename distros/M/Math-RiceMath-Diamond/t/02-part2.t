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

my ( %names, %layout );
for my $row (
    qw(
    0:pauli_diagonal_diamond:1:0:1 1:pauli_channel_diamond:1:1:1
    2:qubit_ptm_diamond:0:1:1 3:depolarizing_diamond:1:0:0
    8:hermitian_eigenvalues:1:0:0:v 9:hermitian_eigen:1:0:0:vc
    10:psd_sqrt:1:0:0:c 11:trace_norm:1:0:0
    12:operator_norm:1:0:0 13:helstrom_success:2:1:0
    14:choi_from_kraus:2:0:0:p 15:choi_of_unitary:1:0:0:u
    16:choi_output_trace:2:0:0:c 17:diamond_bounds:2:0:0
    18:diamond_distance_bounds:2:1:0 23:schatten_norm:1:0:0
    24:state_fidelity:1:1:0 25:weyl_channel_diamond:1:1:1
    26:dephasing_diamond:1:0:0 27:weyl_channel_choi:1:0:1:u
    )
    )
{
    my ( $id, $name, @shape ) = split /:/x, $row;
    $names{$id}  = $name;
    $layout{$id} = \@shape;
}

sub arguments {
    my ( $id, @v ) = @_;
    my ( $scalars, $prefix, $real, $output ) = @{ $layout{$id} };
    my @args = splice @v, 0, $scalars;
    my @out;
    return ( [ @args, @v ], [] ) if $id == 3 || $id == 26;
    my $p = $id == 23 ? shift @v : undef;
    if ($prefix) {
        my $count = shift @v;
        push @args, $real ? [ splice @v, 0, $count ] : complex_list( splice @v, 0, 2 * $count );
    }
    push @args, $real ? [@v] : complex_list(@v);
    push @args, $p if $id == 23;
    my $d = $args[0];
    $output //= q{};
    push @out, [ (0) x $d ] if $output =~ /v/x;
    my %sizes = ( vc => $d * $d, c => $d * $d, p => ( $d * ( $args[1] // 0 ) )**2, u => $d**4 );
    push @out, [ map { [ 0, 0 ] } 1 .. $sizes{$output} ] if exists $sizes{$output};
    return ( [ @args, @out ], \@out );
}
my $results = $ENV{RICEMATH_DIAMOND_RESULTS} // 'target/perl/fixture_results.tsv';
open my $fh, '<', $results or croak "Rust results $results: $!";
my @lines = <$fh>;
close $fh;
my %seen;
for my $line (@lines) {
    chomp $line;
    my ( $tag, $type, $id, $case, $input, $expected, $status ) = split /\t/x, $line;
    next if $tag ne 'R' || !exists $names{$id} || $status || ( $seen{"$type:$id"} // 0 ) >= 2;
    my @v = map { unpack 'd>', pack 'H*', $_ } split /,/x, $input;
    my ( $args, $outputs ) = arguments( $id, @v );
    my $name   = $names{$id} . ( $type eq 'f32' ? '_f32' : q{} );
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
    for my $type (qw(f64 f32)) { is( $seen{"$type:$id"}, 2, "$names{$id} $type two inputs" ); }
}

# Given bad dimensions, each module throws the C detail with its encoded position.
for my $case (
    [ choi_of_unitary       => [ 0, [], [] ], 'd' ],
    [ hermitian_eigenvalues => [ 0, [], [] ], 'd' ],
    [ diamond_bounds        => [ 0, 1, [] ],  'd_in' ],
    [ trace_norm            => [ 0, [] ],     'd' ],
    [ depolarizing_diamond  => [ 0, 0, 0 ],   'd' ]
    )
{
    my ( $name, $args, $field ) = @{$case};
    my $error;
    eval { Math::RiceMath::Diamond->can($name)->( @{$args} ); 1 } or $error = $@;
    isa_ok( $error, ['Math::RiceMath::Diamond::Error::InvalidInput'] );
    is( [ $error->status, $error->kind, $error->kind_name, $error->position, $error->field ],
        [ 257,            1,            'invalid_input',   0,                $field ],
        "$name C detail"
    );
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
