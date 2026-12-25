#!/usr/bin/env perl
# Generator of @KILLER in t/cor.edges.R.t: 100 numbers in the order that drives
# LIKER_DEFINE_SORT's introsort (LikeR.xs) through all of its 2 * floor(log2 n)
# partitions, so that its heapsort runs.  This is M. D. McIlroy's adversary, "A
# Killer Adversary for Quicksort", Software: Practice and Experience 29 (1999),
# 341-344, played against a copy of that introsort.  Run it with no arguments;
# the test never calls it.  Its last line of output is how many elements each
# heapsort was given.
use strict; use warnings;
my $n = 100;
my $ISORT = 16; # LIKER_SORT_ISORT_MAX
my $gas = $n;   # larger than every value the adversary hands out
my @val = ($gas) x $n;
my ($solid, $cand, @heap) = (0, 0);
sub less {
	my ($x, $y) = @_;
	if ($val[$x] == $gas && $val[$y] == $gas) { $val[ $x == $cand ? $x : $y ] = $solid++ }
	if    ($val[$x] == $gas) { $cand = $x }
	elsif ($val[$y] == $gas) { $cand = $y }
	return $val[$x] < $val[$y];
}
sub introsort {
	my ($a, $lo, $len, $depth) = @_;
	while ($len > $ISORT) {
		if ($depth-- == 0) { push @heap, $len; return }
		my ($l, $m, $h) = ($lo, $lo + ($len >> 1), $lo + $len - 1);
		@$a[$l, $m] = @$a[$m, $l] if less(@$a[$m, $l]);
		if (less(@$a[$h, $m])) {
			@$a[$h, $m] = @$a[$m, $h];
			@$a[$l, $m] = @$a[$m, $l] if less(@$a[$m, $l]);
		}
		my ($piv, $i, $j) = ($a->[$m], $l, $h);
		while (1) {
			$i++ while less($a->[$i], $piv);
			$j-- while less($piv, $a->[$j]);
			last if $i >= $j;
			@$a[$i, $j] = @$a[$j, $i];
			$i++; $j--;
		}
		my $left = $j - $lo + 1;
		if ($left < $len - $left) { introsort($a, $lo, $left, $depth); $lo += $left; $len -= $left }
		else                      { introsort($a, $lo + $left, $len - $left, $depth); $len = $left }
	}
}
my $lg = 0;
for (my $t = $n; $t > 1; $t >>= 1) { $lg++ }
introsort([ 0 .. $n - 1 ], 0, $n, 2 * $lg);
for (@val) { $_ = $solid++ if $_ == $gas }
print join(',', @val), "\n", "heapsort: @heap\n";
