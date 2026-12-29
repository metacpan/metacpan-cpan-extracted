#!/usr/bin/env perl

# A heatmap's column names along the top were level too, and are now turned
# the same way, rising to the right, with room made above the plot.
#
# Category names along the x axis of a stacked bar or combo chart were always
# level, so dates and other long names ran into each other.  Now each chart
# measures the widest name against the width of a band and, when one does not
# fit, draws them at 45 degrees and widens the bottom margin, so the names and
# the axis title stay inside the chart.  What the browser lays out cannot be
# checked here; these check that the charts do the measuring and turning.
#
# A stacked chart's segments also came out of a hash, in a new order (so new
# colours) on every run; they now keep the order the data first names them.

use strict;
use warnings;

use Test::Most;

use HTML::D3;

my @days = map { "2026-11-$_" } 10 .. 20;

my %cases = (
	render_stacked_bar_snippet => [ [ map { { cat => $_, seg => 'pass', val => 1 } } @days ], { x_label => 'day' } ],
	render_combo_snippet       => [ [ map { { x => $_, bar_val => 1, line_val => 2 } } @days ] ],
);

for my $method (sort keys %cases) {
	my $html = HTML::D3->new(title => 'T')->$method(@{ $cases{$method} })->{html};

	like($html, qr/var rotateX = false;/, "$method decides whether to turn the names");
	like($html, qr/getComputedTextLength\(\)/, "$method measures them");
	like($html, qr/margin\.bottom \+= grow;\s+innerH\s+-= grow;/, "$method makes room below the plot");
	like($html, qr/if \(rotateX\) xAxisG\.selectAll\("text"\)\.attr\("transform","rotate\(-45\)"\)/,
		"$method turns them when they do not fit");
	my ($fit)   = $html =~ /var rotateX = false;/g ? ($-[0]) : ();
	my ($scale) = $html =~ /var xScale = d3\.scaleBand\(\)/g ? ($-[0]) : ();
	ok(defined($fit) && defined($scale) && $fit < $scale, "$method measures before it lays out the axis");
}

subtest 'a bar chart turns long names that do not fit under its bars' => sub {
	my $html = HTML::D3->new(title => 'T')->render_bar_chart_snippet(
		[ map { [ "Angels From the Realms of Glory $_", $_ ] } 1 .. 5 ], { x_label => 'video' })->{html};
	like($html, qr/var rotateX = false;/, 'it decides whether to turn the names');
	like($html, qr/getComputedTextLength\(\)/, 'it measures them');
	like($html, qr/margin\.bottom \+= grow;\s+innerH\s+-= grow;/, 'it makes room below the plot');
	like($html, qr/if \(rotateX\) g\.selectAll\("\.bc-x-axis text"\)\s+\.attr\("transform", "rotate\(-45\)"\)/,
		'it turns them when they do not fit');
	like($html, qr/var rotateX = false;.*?var xScale = d3\.scaleBand\(\)/s, 'it measures before it lays out the axis');
	my $h = HTML::D3->new(title => 'T')->render_bar_chart_snippet(
		[ map { [ "Item $_", $_ ] } 1 .. 4 ], { orientation => 'horizontal' })->{html};
	unlike($h, qr/var rotateX/, 'a horizontal bar chart has nothing to turn');
};

subtest 'a heatmap turns its column names along the top' => sub {
	my $html = HTML::D3->new(title => 'T')->render_heatmap_snippet(
		[ map { [ $_, 'owner', 1 ] } @days ], { y_label => 'owner' })->{html};
	like($html, qr/var rotateX = false;/, 'it decides whether to turn the names');
	like($html, qr/axisTop\(d3\.scaleBand\(\)\.domain\(xLabels\)[^\n]*\n[^\n]*\n\s+probe\.selectAll\("text"\)\.each\(function\(\) \{\n\s+try \{ widest = Math\.max\(widest, this\.getComputedTextLength\(\)\)/,
		'it measures the column names');
	like($html, qr/margin\.top \+= growTop;\s+innerH\s+-= growTop;/, 'it makes room above the plot');
	like($html, qr/margin\.right \+= growRight;\s+innerW\s+-= growRight;/, 'and to the right for the last name');
	like($html, qr/if \(rotateX\) xAxisG\.selectAll\("text"\)\.attr\("transform", "rotate\(-45\)"\)\.style\("text-anchor", "start"\)/,
		'it turns them, rising to the right, when they do not fit');
	my ($fit)   = $html =~ /var rotateX = false;/g ? ($-[0]) : ();
	my ($scale) = $html =~ /var xScale = d3\.scaleBand\(\)/g ? ($-[0]) : ();
	ok(defined($fit) && defined($scale) && $fit < $scale, 'it measures before it lays out the columns');
};

subtest 'a horizontal stacked chart has nothing to turn' => sub {
	my $html = HTML::D3->new(title => 'T')->render_stacked_bar_snippet(
		[ map { { cat => $_, seg => 'a', val => 1 } } @days ], { orient => 'h' })->{html};
	like($html, qr/var rotateX = false;/, 'rotateX is still defined');
	unlike($html, qr/getComputedTextLength/, 'but nothing is measured');
};

subtest 'segments keep the order the data names them' => sub {
	my @segs = map { "s$_" } 1 .. 20;
	my $rows = [ map { { cat => 'c', seg => $_, val => 1 } } @segs ];
	for my $run (1 .. 3) {
		my $html = HTML::D3->new(title => 'T')->render_stacked_bar_snippet($rows)->{html};
		my ($json) = $html =~ /var segs = (\[[^\]]*\]);/;
		is($json, '[' . join(',', map { qq{"$_"} } @segs) . ']', "run $run: first named, first listed");
	}
};

done_testing();
