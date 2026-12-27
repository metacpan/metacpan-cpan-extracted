#!/usr/bin/env perl
# render_multi_series_line_chart_snippet: colours => [...] names each series' colour.

use strict;
use warnings;

use Test::Most;
use_ok('HTML::D3');

my $chart = HTML::D3->new(title => 'Colours');
my @series = (
	{ name => 'Last year', data => [ { label => 'Jan', value => 1 }, { label => 'Feb', value => 2 } ] },
	{ name => 'This year', data => [ { label => 'Jan', value => 3 }, { label => 'Feb', value => 4 } ] },
);

sub palette_of {
	my $html = shift;
	return $html =~ /d3\.scaleOrdinal\((\[[^\]]*\])\)/ ? $1 : undef;
}

my $default = palette_of($chart->render_multi_series_line_chart_snippet(\@series)->{html});
ok(defined $default, 'the default draws with a palette array');
is(palette_of($chart->render_multi_series_line_chart_snippet(\@series, { scheme => 'set2' })->{html}) ne $default ? 1 : 0, 1,
	'a scheme still changes it');

my $own = palette_of($chart->render_multi_series_line_chart_snippet(\@series,
	{ colours => ['#e6b800', '#1f6fd0'] })->{html});
is($own, '["#e6b800","#1f6fd0"]', 'colours are the palette, in order');

is(palette_of($chart->render_multi_series_line_chart_snippet(\@series,
	{ colours => ['#e6b800', 'red'], scheme => 'set2' })->{html}), '["#e6b800","red"]', 'colours win over scheme');

is(palette_of($chart->render_multi_series_line_chart_snippet(\@series,
	{ colours => ['#e6b800', '"></script><script>alert(1)//', 'rgb(10, 20, 30)'] })->{html}),
	'["#e6b800","rgb(10, 20, 30)"]', 'a value that is not a colour is left out');

is(palette_of($chart->render_multi_series_line_chart_snippet(\@series, { colours => [] })->{html}), $default, 'an empty list leaves the default');
is(palette_of($chart->render_multi_series_line_chart_snippet(\@series, { colours => ['<b>'] })->{html}), $default, 'a list with no colour leaves the default');
is(palette_of($chart->render_multi_series_line_chart_snippet(\@series, { colours => 'red' })->{html}), $default, 'a string is not a list');

unlike($chart->render_multi_series_line_chart_snippet(\@series, { colours => ['#abc', '</script>'] })->{html}, qr{</script><script>alert},
	'nothing from colours can end the script');

# x_domain: the axis in the caller's order, though the first series lacks Jan.
my @late = (
	{ name => 'Last', data => [ { label => 'Nov', value => 1 }, { label => 'Dec', value => 2 } ] },
	{ name => 'This', data => [ { label => 'Jan', value => 3 }, { label => 'Nov', value => 4 } ] },
);
sub domain_of { my $h = shift; $h =~ /var allLabels\s*=\s*(\[[^\]]*\])/ ? $1 : undef }
is(domain_of($chart->render_multi_series_line_chart_snippet(\@late)->{html}), '["Nov","Dec","Jan"]', 'without x_domain, as met');
is(domain_of($chart->render_multi_series_line_chart_snippet(\@late, { x_domain => [qw(Jan Feb Nov Dec)] })->{html}),
	'["Jan","Feb","Nov","Dec"]', 'x_domain names the axis, empty places too');
is(domain_of($chart->render_multi_series_line_chart_snippet(\@late, { x_domain => ['Dec'] })->{html}),
	'["Dec","Nov","Jan"]', 'a label it does not name follows');
is(domain_of($chart->render_multi_series_line_chart_snippet(\@late, { x_domain => 'Jan' })->{html}),
	'["Nov","Dec","Jan"]', 'a string is not a list');
my $back = $chart->render_multi_series_line_chart_snippet(
	[ { name => 'Back', data => [ { label => 'Dec', value => 1 }, { label => 'Nov', value => 2 } ] } ],
	{ x_domain => [qw(Nov Dec)] })->{html};
my ($data) = $back =~ /var series\s*=\s*(.*?);\n/;
is_deeply([ $data =~ /"label":"(\w+)"/g ], [qw(Nov Dec)], 'points follow the axis');

done_testing;
