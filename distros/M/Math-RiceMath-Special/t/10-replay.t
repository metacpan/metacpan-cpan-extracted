package main;
use 5.020;
use strict;
use warnings;
use autodie;
use Test2::V0;
use File::Temp qw(tempfile);
use FindBin    qw($Bin);
use lib "$Bin/lib";
use Replay;
use File::Spec;
skip_all('repository checkout and RICEMATH_SPECIAL_RESULTS required')
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' )
    && !$ENV{RICEMATH_SPECIAL_RESULTS};

# Given no result path, when replay starts, then the diagnostic names the variable.
{
    local $ENV{RICEMATH_SPECIAL_RESULTS} = undef;
    like(
        dies { Replay::read_rows(); },
        qr/RICEMATH_SPECIAL_RESULTS/xms,
        "missing result path names RICEMATH_SPECIAL_RESULTS"
    );
}

my ( $rows, $end ) = Replay::read_rows();
my ( %counts, %seen );
my @differences;

# Given Rust results, when public Perl functions run, then codes, bits and fields agree.
for my $row ( @{$rows} ) {
    $counts{ $row->[0] }++;
    $seen{ $row->[0] }{ $row->[1] } = 1;
    my $difference = Replay::compare_row($row);
    push @differences, "$row->[0] $row->[1] $row->[2]: $difference" if defined $difference;
}
note( "replayed " . scalar( @{$rows} ) . " rows; differences " . scalar @differences );
note($_) for @differences[ 0 .. ( $#differences < 9 ? $#differences : 9 ) ];
is( scalar @differences, 0, "every R line matches the Rust core" );

# Given END, when counted, then no row is lost and both precisions cover every emitted function.
is( scalar @{$rows}, $end,                         "R count equals END" );
is( \%counts,        { f64 => 4057, f32 => 3139 }, "fixture counts by precision" );
for my $precision (qw(f64 f32)) {
    is( [ sort keys %{ $seen{$precision} } ],
        [ sort { $a cmp $b } Replay::emitted_names() ],
        "$precision covers every function emitted by the Rust fixture generator"
    );
}

# Given a changed expectation, when compared, then replay detects each mismatch.
for my $precision (qw(f64 f32)) {
    my ($success) = grep { $_->[0] eq $precision && $_->[4] == 0 } @{$rows};
    my ($invalid) = grep { $_->[0] eq $precision && ( $_->[4] & 255 ) == 1 } @{$rows};
    my @changed   = @{$success};
    substr $changed[5], -1, 1, substr( $changed[5], -1 ) eq "0" ? "1" : "0";
    like(
        Replay::compare_row( \@changed ),
        qr/result[ ]bits/xms,
        "$precision detects changed bits"
    );
    @changed = @{$success};
    $changed[4] = 2;
    like( Replay::compare_row( \@changed ), qr/status/xms, "$precision detects changed status" );
    @changed = @{$invalid};
    $changed[6] = "wrong_field";
    like( Replay::compare_row( \@changed ), qr/field/xms, "$precision detects changed field" );
}

# Given malformed protocol records, when read, then parsing fails before replay.
my $result_line = join "\t", "R", @{ $rows->[0] };
for my $case (
    [ "$result_line\n",        qr/missing[ ]END/xms, "missing END" ],
    [ "END 0\nEND 0\n",        qr/after[ ]END/xms,   "duplicate END" ],
    [ "END 0\n$result_line\n", qr/after[ ]END/xms,   "row after END" ],
    [ "END invalid\n",         qr/invalid[ ]R/xms,   "invalid END" ],
    [ "R\tinvalid\n",          qr/invalid[ ]R/xms,   "invalid R" ],
    )
{
    my ( $handle, $path ) = tempfile( UNLINK => 1 );
    print {$handle} $case->[0];
    close $handle;
    local $ENV{RICEMATH_SPECIAL_RESULTS} = $path;
    like( dies { Replay::read_rows(); }, $case->[1], $case->[2] );
}

done_testing;
1;
