package main;
use strict;
use warnings;
use Carp       qw(croak);
use FindBin    qw($Bin);
use IPC::Open3 qw(open3);
use Symbol     qw(gensym);

use Test2::V0;
use lib "$Bin/lib";
use Replay;

plan( skip_all => 'no RICEMATH_ACTIVITY_RESULTS outside a repository checkout' )
    if !$ENV{RICEMATH_ACTIVITY_RESULTS} && !-e "$Bin/../../.git";

croak 'RICEMATH_ACTIVITY_RESULTS must name the Rust fixture_results.tsv'
    if !$ENV{RICEMATH_ACTIVITY_RESULTS};

# Given Rust fixture results, when replayed through public subs, then all bits,
# status kinds and detail fields match; report only the first ten differences.
my ( $rows, $end ) = Replay::read_results();
my ( @differences, %seen );
for my $row ( @{$rows} ) {
    $seen{ $row->[1] }{ $row->[2] }++;
    my $difference = Replay::compare_call($row);
    push @differences, $difference if defined $difference;
}
note $_ for @differences[ 0 .. ( @differences < 10 ? $#differences : 9 ) ];
note scalar @{$rows} . ' replayed lines; ' . scalar @differences . ' differences';
is( scalar @differences, 0, 'every R line has equal status, bits and detail field' );

# Given the complete file, when counted, then END and both precisions cover all functions.
is( scalar @{$rows}, $end, 'R count equals END' );
for my $type (qw(f64 f32)) {
    is( [ sort { $a <=> $b } keys %{ $seen{$type} // {} } ],
        [ 0 .. Replay::function_count() - 1 ],
        "$type covers every function"
    );
}

# Given a changed reference column, when compared, then no mismatch is ignored.
for my $type (qw(f64 f32)) {
    my ($success) = grep { $_->[1] eq $type && $_->[6] == 0 } @{$rows};
    my ($failure) = grep { $_->[1] eq $type && $_->[6] == 1 } @{$rows};
    for my $column ( 5, 6, 7 ) {
        my @changed = @{ $column == 7 ? $failure : $success };
        if ( $column == 5 ) {
            my $digit = substr $changed[5], -1, 1;
            substr $changed[5], -1, 1, $digit eq '0' ? '1' : '0';
        }
        elsif ( $column == 6 ) { $changed[6]++ }
        else                   { $changed[7] = 'wrong_field' }
        ok( defined Replay::compare_call( \@changed ), "$type detects changed column $column" );
    }
}

# Given no results variable, when the test starts, then it fails naming that variable.
{
    local $ENV{RICEMATH_ACTIVITY_RESULTS} = undef;
    like(
        dies { Replay::read_results() },
        qr/RICEMATH_ACTIVITY_RESULTS/xms,
        'missing reference variable fails explicitly'
    );
    my $errors   = gensym;
    my $pid      = open3( undef, my $output, $errors, $^X, "-I$Bin/../lib", "$Bin/10-replay.t" );
    my @messages = <$errors>;
    close $errors or croak "close child stderr: $!";
    close $output or croak "close child stdout: $!";
    waitpid $pid, 0;
    isnt( $?, 0, 'test invocation fails without results variable' );
    like(
        join( q{}, @messages ),
        qr/RICEMATH_ACTIVITY_RESULTS/xms,
        'test invocation names missing variable'
    );
}
done_testing;
1;
