package main;
use strict;
use warnings;
use Test2::V0;
use Carp    qw(croak);
use FindBin ();
use lib "$FindBin::Bin/lib";
use Replay ();
plan skip_all => 'repository checkout required'
    if !-e "$FindBin::Bin/../../.git" && !$ENV{RICEMATH_FLUID_NETWORK_RESULTS};

#<<<

# Given an unset results variable, when reading, then the error names it.
{
    local $ENV{RICEMATH_FLUID_NETWORK_RESULTS} = undef;
    like( dies { Replay::read_rows() }, qr/RICEMATH_FLUID_NETWORK_RESULTS/msx,
        'missing reference variable is fatal' );
}

# Given native references, when replayed, then status, bits and detail agree.
my $rows = Replay::read_rows();
# Given reference bits, when decoded and packed, then both precisions roundtrip.
is( Replay::encode_bits( Replay::decode_bits( $rows->[0][4] ) ), $rows->[0][4],
    'double wire bits roundtrip' );
my ($single_row) = grep { $_->[1] eq 'f32' && $_->[6] == 0 && $_->[2] < 10 } @{$rows};
is( Replay::encode_bits( [ map { Replay::single($_) }
            @{ Replay::decode_bits( $single_row->[5] ) } ] ), $single_row->[5],
    'single result bits roundtrip' );
my ( %seen, %counts, @differences );
my $different = 0;
for my $row ( @{$rows} ) {
    $seen{"$row->[1]:$row->[2]"}++;
    $counts{ $row->[1] }++;
    my $difference = Replay::compare_row($row);
    if ( length $difference ) {
        push @differences, $difference if $different < 10;
        $different++;
    }
}
note($_) for @differences;
note( 'replayed ' . scalar( @{$rows} ) . " rows: f64=$counts{f64}, f32=$counts{f32}; differences=$different" );
is( $different, 0, 'every R line has equal status, result bits and detail field' );

# Given a complete file, when counted, then END and both catalogues agree.
for my $precision (qw(f64 f32)) {
    for my $id ( 0 .. Replay::function_count() - 1 ) {
        ok( $seen{"$precision:$id"}, "$precision function $id has a line" );
    }
}

# Given malformed protocol records, when parsed, then they are rejected.
my $line = join "\t", @{ $rows->[0] };
my @unknown = @{ $rows->[0] };
$unknown[2] = Replay::function_count();
for my $text (
    $line, "$line\nEND 0", "$line\nEND 1\n$line",
    join( "\t", @unknown ) . "\nEND 1",
    join( "\t", @{ $rows->[0] }[ 0 .. 6 ] ) . "\nEND 1",
    )
{
    open my $input, '<', \$text or croak "scalar input: $!";
    like( dies { Replay::parse_rows($input) }, qr/\S/msx, 'invalid protocol fails' );
    close $input or croak "scalar input: $!";
}
done_testing;
#>>>
1;
