package main;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Native;

# Given no results variable outside a git clone, when this test starts, then it skips.
# Given no C library, when this test starts, then it skips with the reason.
BEGIN {
    Native::skip_all_without_library();
    Native::skip_all_without_results( -e "$Bin/../../.git" );
}
use Replay;

# Given no results variable, when this test starts, then it fails and names the variable.
my $lines = Replay::fixture_lines();
is( Replay::bits( Replay::decode('8000000000000000,3ff0000000000000') ),
    '8000000000000000,3ff0000000000000',
    'double bit helpers preserve signed zero'
);
is( Replay::single_bits( Replay::decode('8000000000000000,3ff0000000000000') ),
    '80000000,3f800000', 'single bit helper preserves signed zero' );
{
    local $ENV{RICEMATH_ENERGY_BASIC_RESULTS} = undef;
    delete $ENV{RICEMATH_ENERGY_BASIC_RESULTS};
    like(
        dies { Replay::fixture_lines(); },
        qr/RICEMATH_ENERGY_BASIC_RESULTS/xms,
        'missing results variable is named'
    );
}

# Given native results, when replayed through public subs, then bits, codes and fields agree.
my ( %counts, %seen, @differences );
my $end;
my $rows = 0;
for my $line ( @{$lines} ) {
    if ( $line =~ m{\AEND[ ]([0-9]+)\z}xms ) {
        ok( !defined $end, 'one END line' );
        $end = 0 + $1;
        next;
    }
    die "END must be last\n" if defined $end;
    my $difference = Replay::replay_row($line);
    push @differences, $difference if defined $difference;
    my ( undef, $precision, $name ) = split /\t/xms, $line;
    $counts{$precision}++;
    $seen{$precision}{$name} = 1;
    $rows++;
}
note($_) for @differences[ 0 .. ( @differences < 10 ? $#differences : 9 ) ];
note(     "Replayed $rows rows; f64="
        . ( $counts{f64} // 0 )
        . '; f32='
        . ( $counts{f32} // 0 )
        . '; differences='
        . scalar @differences );
is( scalar @differences, 0, 'all statuses, result bits and detail fields match' );

# Given the stream, when counted, then END and both precision function sets are complete.
is( $rows,    $end,                         'R count equals END' );
is( $rows,    13524,                        'complete native fixture stream' );
is( \%counts, { f64 => 6766, f32 => 6758 }, 'both precisions replayed' );
for my $precision (qw(f64 f32)) {
    is( [ sort keys %{ $seen{$precision} } ],
        [ Replay::function_names() ],
        "$precision every fixture function has a line"
    );
}

# Given a changed reference, when compared, then each part of the comparison detects it.
my ($success) = grep { /\AR\t/xms && ( split /\t/xms, $_ )[5] eq '0' } @{$lines};
my ($failure) = grep { /\AR\t/xms && ( split /\t/xms, $_ )[5] =~ m{\A[1-9]}xms } @{$lines};
for my $case (
    [ $success, 6, '0000000000000000' ],
    [ $success, 5, '999' ],
    [ $failure, 7, 'wrong_field' ]
    )
{
    my ( $line, $column, $replacement ) = @{$case};
    my @fields = split /\t/xms, $line;
    $fields[$column] = $replacement;
    ok( defined Replay::replay_row( join "\t", @fields ), "changed column $column is detected" );
}
done_testing;
1;
