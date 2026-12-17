package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use autodie qw(open);
use English qw(-no_match_vars);
use FindBin qw($Bin);
use lib "$Bin/lib";
use Replay;

# Given a tree outside a git clone and no results file, skip.
plan( skip_all => 'repository checkout required: RICEMATH_COMBUSTION_RESULTS is not set' )
    if !-e "$Bin/../../.git"
    && !( defined $ENV{RICEMATH_COMBUSTION_RESULTS} && $ENV{RICEMATH_COMBUSTION_RESULTS} ne q{} );

# Given an unset results variable, fail before reading files or building callbacks.
my $path = $ENV{RICEMATH_COMBUSTION_RESULTS};
die "RICEMATH_COMBUSTION_RESULTS is not set\n" if !defined $path || $path eq '';

# Given an unset variable, a fresh invocation must report its name and fail.
{
    local $ENV{RICEMATH_COMBUSTION_RESULTS} = undef;
    my $script = 'open STDERR, q{>&}, STDOUT or die; exec $^X, @ARGV or die;';
    open my $child, '-|', $EXECUTABLE_NAME, '-e', $script, '-Iperl/lib', "-I$Bin/lib",
        "$Bin/10-replay.t";
    my @messages = <$child>;
    my $closed   = close $child;
    ok( !$closed && $CHILD_ERROR != 0, 'unset results variable fails' );
    like(
        join( '', @messages ),
        qr/RICEMATH_COMBUSTION_RESULTS[ ]is[ ]not[ ]set/xms,
        'failure names RICEMATH_COMBUSTION_RESULTS'
    );
}

# Given the results file, replay every R line through the public Perl functions.
my ( $rows, $end ) = Replay::read_lines($path);
my $replay = Replay->new();
my ( @differences, %seen );
for my $row ( @{$rows} ) {
    my ( $precision, $name ) = @{$row};
    $seen{$precision}{$name}++;
    push @differences, $replay->compare($row);
}
note($_) for @differences[ 0 .. ( @differences < 10 ? $#differences : 9 ) ];
note( scalar @{$rows} . ' replayed lines; ' . scalar @differences . ' differences' );
is( scalar @differences, 0, 'every R line has equal status, result bits and detail field' );

# Given the file, the R count equals END and every function has a line in both precisions.
is( scalar @{$rows}, $end, 'R count equals END' );
for my $precision (qw(f64 f32)) {
    is( [ sort keys %{ $seen{$precision} // {} } ],
        [ sort( Replay::function_names() ) ],
        "$precision covers every function"
    );
}

# Given altered expectations, the comparison must detect each kind of mismatch.
my ($success) = grep { $_->[5] eq '0' } @{$rows};
my ($failure) = grep { $_->[6] ne '-' } @{$rows};
for my $change (
    [ $success, 4, '-',           'bits' ],
    [ $success, 5, '1',           'status' ],
    [ $failure, 6, 'wrong_field', 'detail' ]
    )
{
    my ( $original, $column, $replacement, $kind ) = @{$change};
    my @changed = @{$original};
    $changed[$column] = $replacement;
    my @found = $replay->compare( \@changed );
    like( join( '\n', @found ), qr/\Q$kind\E/xms, "detects altered $kind" );
}
done_testing();
1;
