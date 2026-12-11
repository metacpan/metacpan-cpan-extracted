#!/usr/bin/env perl

# A y axis title is turned a quarter and drawn left of the axis.  It used to
# sit a fixed distance from the plot, so long tick labels (a heatmap's row
# names; a big number) ran under it.  Now each chart measures its y axis once
# drawn and puts the title left of the widest label, and the heatmap first
# widens its left margin, taking from the plot, so long row names are not cut
# off at the edge of the chart.  What the browser lays out cannot be checked
# here; these check that every chart with a y title does the measuring.

use strict;
use warnings;

use Test::Most;

use HTML::D3;

my @pairs  = (['Alpha', 300], ['Beta', 150]);
my $series = [ { name => 'N', data => [ { label => 'Jan', value => 1 }, { label => 'Feb', value => 2 } ] } ];

my %cases = (
	render_heatmap_snippet                 => [ [ ['Jan', 'A very long row name indeed, longer than the margin', 1] ], { y_label => 'owner' } ],
	render_multi_series_line_chart_snippet => [ $series, { y_label => 'Total' } ],
	render_scatter_chart_snippet           => [ [ [1, 2], [3, 4] ], { y_label => 'Total' } ],
	render_combo_snippet                   => [ [ { x => 'Q1', bar_val => 1, line_val => 2 } ], { bar_label => 'Total' } ],
);

for my $method (sort keys %cases) {
	my $out  = HTML::D3->new(title => 'T')->$method(@{ $cases{$method} });
	my $html = ref $out eq 'HASH' ? $out->{html} : $out;
	like($html, qr/var yAxisG = /, "$method keeps its y axis to measure");
	like($html, qr/rotate\(-90\)[^;]*?Math\.min\([^;]*yAxisG\.node\(\)\.getBBox\(\)\.x/s,
		"$method puts the y title left of the axis's widest label");
}

my $hm = HTML::D3->new(title => 'T', width => 900)->render_heatmap_snippet(
	[ ['Jan', 'A row name', 1] ], { y_label => 'owner' });
$hm = $hm->{html} if ref $hm eq 'HASH';
like($hm, qr/probe\.node\(\)\.getBBox\(\)\.width/, 'the heatmap measures its row names');
like($hm, qr/innerW - 0\.4 \* 900/, 'and keeps at least 40% of the width for the plot');
like($hm, qr/margin\.left \+= grow;\s*innerW\s*-= grow;/, 'taking what it widens the margin by from the plot');

done_testing();
