#!/usr/bin/env perl
use 5.020;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Replay;

# Outside a git clone without a results file, the replay has no input.
plan( skip_all => 'repository checkout or RICEMATH_OPTIM_SMALL_RESULTS required' )
    if !-e "$Bin/../../.git" && !defined $ENV{RICEMATH_OPTIM_SMALL_RESULTS};
my ( $rows, $end ) = Replay::load_rows();
my ( %seen, @differences, @limits );
my $number = 0;
for my $row ( @{$rows} ) {
    ++$number;
    $seen{"$row->[0] $row->[1]"}++;
    push @limits, "$number:$row->[0]:$row->[1]:$row->[2]" if ( $row->[5] & 255 ) == 3;
    my $difference = Replay::compare_call($row);
    push @differences, "row $number @{$row}[0..2]: $difference"
        if defined $difference;
}
note $_ for @differences[ 0 .. ( @differences < 10 ? $#differences : 9 ) ];
note scalar( @{$rows} ) . " replayed lines; " . scalar(@differences) . ' differences';
is scalar @differences, 0,
    'Given Rust rows, when replayed, then status, successful bits and field agree';

# Owner waiver: these 14 IterationLimit rows compare status and field only.
my @expected_limits = qw(
    48:f64:0:parabola 97:f64:1:parabola 150:f64:2:edge
    202:f64:8:rosenbrock 255:f64:9:rosenbrock 423:f64:10:exp_fit 428:f64:11:exp_fit
    465:f32:0:parabola 500:f32:1:parabola 553:f32:2:edge
    581:f32:8:rosenbrock 610:f32:9:rosenbrock 778:f32:10:exp_fit 783:f32:11:exp_fit
);
is scalar @limits, 14, 'Given Rust rows, when replayed, then 14 IterationLimit rows are checked';
is \@limits,       \@expected_limits, 'IterationLimit waiver covers exactly the listed rows';
note scalar(@limits) . ' IterationLimit rows compared by status and field';
is scalar @{$rows}, $end, 'Given rows, when counted, then R count equals END';

for my $precision (qw(f32 f64)) {
    for my $id ( Replay::function_ids() ) {
        ok $seen{"$precision $id"}, "$precision function $id has a line";
    }
}
{
    local $ENV{RICEMATH_OPTIM_SMALL_RESULTS} = undef;
    delete $ENV{RICEMATH_OPTIM_SMALL_RESULTS};
    like dies { Replay::load_rows(); }, qr/RICEMATH_OPTIM_SMALL_RESULTS/xms,
        'Given unset results variable, when loaded, then failure names the variable';
}
done_testing;
