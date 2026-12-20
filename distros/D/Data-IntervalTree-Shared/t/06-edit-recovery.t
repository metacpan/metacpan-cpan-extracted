use strict;
use warnings;
use Test::More;
use Config;
use File::Temp qw(tempdir);
use FindBin qw($Bin);
use Text::ParseWords qw(shellwords);
use Data::IntervalTree::Shared;

my $dir = tempdir('edit-recovery-XXXXXX', DIR => '.', CLEANUP => 1);
my $test = "$dir/edit-recovery";
my @cc = (shellwords($Config{cc}), qw(-std=c11 -D_GNU_SOURCE -DIT_TEST_EDIT -O2 -pthread), "-I$Bin/..");
if (system(@cc, "$Bin/06-edit-recovery.c", '-o', $test) != 0) {
    unless ($ENV{AUTHOR_TESTING}) {
        my $probe = "$dir/compiler.c";
        open my $fh, '>', $probe or die $!;
        print {$fh} "int main(void) { return 0; }\n";
        close $fh or die $!;
        plan skip_all => 'no usable C compiler' if system(@cc, $probe, '-o', "$dir/compiler") != 0;
    }
    fail 'compile the interrupted-edit harness';
    done_testing;
    exit;
}

my @ids = (7, 9, 7, 8, 7, 10);
my @original = map { {id => $ids[$_], lo => $_, hi => $_ + 1} } 0 .. $#ids;
my @removed = grep { $_->{id} != 7 } @original;
my @tail_removed = grep { $_->{id} != 10 } @original;
my @updated = (@removed, map { {id => $_->{id}, lo => 20, hi => 21} } grep { $_->{id} == 7 } @original);

for my $case (
    ['remove-published', 'remove journal published on a clean tree', \@removed, 1],
    ['move-published', 'move count published before copying the tail', \@removed, 1],
    ['tail-published', 'move count published for a tail-only deletion', \@tail_removed, 1],
    ['move-copied', 'tail copied before publishing the reduced count', \@removed, 1],
    ['move-counted', 'reduced count published', \@removed, 1],
    ['move-cleared', 'pending move cleared', \@removed, 1],
    ['second-move', 'second move of a duplicate-id removal published', \@removed, 1],
    ['update-published', 'update journal published on a clean tree', \@updated, 1],
    ['update-written', 'first of several intervals updated', \@updated, 1],
    ['clear-counted', 'clear count reset before clearing the root', [], 0],
) {
    my ($scenario, $label, $expected, $dirty) = @$case;
    subtest $label => sub {
        my $path = "$dir/$scenario.it";
        is system($test, $path, $scenario), 0, 'killed the writer at the requested phase' or return;
        my $tree = Data::IntervalTree::Shared->new($path, 7);
        my $stats = $tree->stats;
        is $stats->{dirty}, $dirty, 'dirty flag after lock recovery';
        is $stats->{count}, scalar @$expected, 'live count after lock recovery';
        is_deeply [$tree->overlaps(0, 25)], $expected, 'normal overlap query matches the recovered intervals';
        is $tree->stats->{dirty}, 0, 'overlap query leaves a clean tree';
        is $tree->add(24, 25, 14), scalar @$expected, 'add appends at the recovered count';
        is_deeply [$tree->overlaps(0, 25)], [@$expected, {id => 14, lo => 24, hi => 25}],
            'existing intervals and the append remain queryable';
    };
}

done_testing;
