#!/usr/bin/env perl

# Every renderer writes only ASCII of its own: what it adds around the data
# (the ellipsis on a shortened name, the dash in a histogram's tooltip) is
# written as a JavaScript escape.  The module has no "use utf8", so a literal
# character outside ASCII in its source is held as its UTF-8 bytes, one
# character each, and a caller that encodes the page (every web framework)
# encodes each byte again: a treemap tile read "Vodafone Li" and three odd
# characters instead of an ellipsis.

use strict;
use warnings;

use Test::Most;

use HTML::D3;

my @pairs  = (['Alpha', 300], ['Beta', 150], ['Gamma', 450]);
my $series = [
	{ name => 'North', data => [ { label => 'Jan', value => 1000 }, { label => 'Feb', value => 1200 } ] },
	{ name => 'South', data => [ { label => 'Jan', value => 700 },  { label => 'Feb', value => 900 } ] },
];

# Each renderer with input it draws.  Snippets return { html => ... }.
my @cases = (
	[ render_bar_chart                                        => [ \@pairs ] ],
	[ render_animated_bar_chart                               => [ \@pairs ] ],
	[ render_line_chart                                       => [ \@pairs ] ],
	[ render_animated_line_chart                              => [ \@pairs ] ],
	[ render_pie_chart                                        => [ \@pairs ] ],
	[ render_animated_pie_chart                               => [ \@pairs ] ],
	[ render_line_chart_with_tooltips                         => [ \@pairs ] ],
	[ render_multi_series_line_chart_with_tooltips            => [ $series ] ],
	[ render_multi_series_line_chart_with_animated_tooltips   => [ $series ] ],
	[ render_multi_series_line_chart_with_legends             => [ $series ] ],
	[ render_multi_series_line_chart_with_interactive_legends => [ $series ] ],
	[ render_bar_chart_snippet                => [ \@pairs ] ],
	[ render_bar_chart_snippet                => [ \@pairs, { animated => 1, orientation => 'horizontal' } ] ],
	[ render_pie_chart_snippet                => [ \@pairs ] ],
	[ render_pie_chart_snippet                => [ \@pairs, { animated => 1, donut => 1 } ] ],
	[ render_line_chart_snippet               => [ \@pairs ] ],
	[ render_zoomable_line_chart_snippet      => [ \@pairs ] ],
	[ render_multi_series_line_chart_snippet  => [ $series ] ],
	[ render_scatter_chart_snippet            => [ [ [10, 20], [30, 40], [50, 15] ] ] ],
	[ render_scatter_chart_snippet            => [ [ [10, 20, {}, { series => 'North' }], [30, 40, {}, { series => 'South' }] ], { colour_by_series => 1 } ] ],
	[ render_heatmap_snippet                  => [ [ ['Jan', 'North', 100], ['Feb', 'South', 30] ] ] ],
	[ render_table_snippet                    => [ [ ['Name', 'Value'], ['Alpha', 300] ], { sortable => 1 } ] ],
	[ render_stacked_bar_snippet              => [ [ { cat => 'East', seg => 'W', val => 1 }, { cat => 'West', seg => 'G', val => 2 } ] ] ],
	[ render_combo_snippet                    => [ [ { x => 'Q1', bar_val => 1, line_val => 2 }, { x => 'Q2', bar_val => 3, line_val => 4 } ] ] ],
	[ render_treemap_snippet                  => [ [ { path => 'Root/A', value => 4 }, { path => 'Root/B', value => 2 } ] ] ],
	[ render_treemap_snippet                  => [ [ { path => 'Root/A long name for a tile', value => 4, color_value => 1 }, { path => 'Root/B', value => 2, color_value => 3 } ] ] ],
	[ render_histogram_snippet                => [ [ 1 .. 30 ] ] ],
	[ render_histogram_snippet                => [ [ { lo => 0, hi => 10, count => 3 }, { lo => 10, hi => 20, count => 5 } ], { binned => 1 } ] ],
);

sub html_of {
	my ($out) = @_;
	return ref($out) eq 'HASH' ? $out->{html} : $out;
}

for my $case (@cases) {
	my ($method, $args) = @{$case};
	my $name = $method . (@{$args} > 1 ? ' (' . join(', ', sort keys %{ $args->[1] }) . ')' : '');
	my $html = html_of(HTML::D3->new(title => 'ASCII')->$method(@{$args}));
	ok(defined($html) && length($html), "$name draws something");
	my @odd = $html =~ /([^\x00-\x7f])/g;
	is(scalar(@odd), 0, "$name writes only ASCII")
		or diag(join(' ', map { sprintf 'U+%04X', ord } @odd[0 .. ($#odd < 4 ? $#odd : 4)]));
}

like(html_of(HTML::D3->new->render_treemap_snippet([ { path => 'Root/A', value => 1 } ])),
	qr/\\u2026/, 'a shortened tile name ends in the escape for an ellipsis');

done_testing();
