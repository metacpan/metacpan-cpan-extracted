package main;
use 5.020;
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Test2::V0;
use Replay                   ();
use Math::RiceMath::Sections ();

skip_all('repository checkout required without RICEMATH_SECTIONS_RESULTS')
    if !-e "$Bin/../../.git" && !$ENV{RICEMATH_SECTIONS_RESULTS};

# Given the native stream, when replayed, then all public results and errors agree.
my ( $rows, $end ) = Replay::read_records();
my ( @differences, %seen, %counts );
for my $row ( @{$rows} ) {
    my ( $kind, $item, $case ) = @{$row};
    $seen{"$kind:$item"}++;
    $counts{$kind}++;
    my $ok = eval { Replay::replay($row); 1 };
    push @differences, "$kind $item $case: $@" if !$ok;
}
note($_) for @differences[ 0 .. ( $#differences < 9 ? $#differences : 9 ) ];
note(
          scalar @{$rows}
        . " replayed lines; f64=$counts{f64}, f32=$counts{f32}; "
        . scalar @differences
        . ' differences' );
is( scalar @differences, 0, 'every R line has identical status, bits and detail field' );

# Given the file, when counted, then END and coverage include both float widths.
is( scalar @{$rows}, $end, 'R count equals END' );
is( $end,            1338, 'all generated fixture rows replayed' );
for my $kind (qw(f64 f32)) {
    is( $counts{$kind}, 669, "$kind row count" );
    ok( $seen{"$kind:$_"}, "$kind $_ has a fixture line" ) for Replay::fixture_functions();
}

# Given the complete API, when inspected, then every public function has a replay mapping.
is( [ sort @Math::RiceMath::Sections::EXPORT_OK ],
    [ sort( Replay::public_functions() ) ],
    'all 32 functions and their f32 twins mapped'
);

my ($single) = grep { $_->[0] eq 'f32' && $_->[4] == 0 } @{$rows};
my $value = Replay::from_bits( ( split /,/xms, $single->[5] )[0] );
is( Replay::to_bits( Replay::round_f32($value) ),
    Replay::to_bits($value), 'f32 bit helper preserves widened native result' );

# Given altered references, when replayed, then status, bits and detail differences fail.
{
    my @row = @{ $rows->[0] };
    $row[4] = 1;
    like( dies { Replay::replay( \@row ) }, qr/expected\s+error/xms, 'detects status mismatch' );
    @row = @{ $rows->[0] };
    substr( $row[5], -1, 1, substr( $row[5], -1, 1 ) eq '0' ? '1' : '0' );
    like( dies { Replay::replay( \@row ) }, qr/result\s+bits\s+differ/xms, 'detects bit mismatch' );
    my ($error) = grep { $_->[4] == 1 } @{$rows};
    @row = @{$error};
    $row[6] = 'incorrect_field';
    like(
        dies { Replay::replay( \@row ) },
        qr/detail\s+field\s+differs/xms,
        'detects detail mismatch'
    );
}

# Given an unset variable, when this test runs, then it fails naming that variable.
{
    local $ENV{RICEMATH_SECTIONS_RESULTS} = undef;
    delete $ENV{RICEMATH_SECTIONS_RESULTS};
    like(
        dies { Replay::read_records() },
        qr/RICEMATH_SECTIONS_RESULTS/xms,
        'missing results path is fatal and names the variable'
    );
}
done_testing;
1;
