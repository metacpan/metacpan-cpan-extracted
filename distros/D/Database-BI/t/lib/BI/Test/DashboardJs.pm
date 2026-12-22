package BI::Test::DashboardJs;

# The table page's script is in static files (public/js), in the order the page
# loads them, so a test that asks "does the page's script do X" asks these.
# dashboard_js() is all of them as one string; dashboard_page($body) is a page's
# own text followed by them, for a test that matches markup and script together.

use strict;
use warnings;
use Exporter 'import';
use Mojo::File qw(path);
use Test::More ();

our @EXPORT_OK = qw(dashboard_js dashboard_page js_like js_unlike);

sub dashboard_js {
	my @files = ('public/js/parse_accounting.js', sort map { $_->to_string } @{ path('public/js/dashboard')->list->to_array });
	return join "\n", map { path($_)->slurp } @files;
}

sub dashboard_page {
	my ($body) = @_;
	return $body . "\n" . dashboard_js();
}

# js_like($re, $name) / js_unlike: a Test::More check against the script.
sub js_like {
	my ($re, $name) = @_;
	local $Test::Builder::Level = $Test::Builder::Level + 1;
	return Test::More::like(dashboard_js(), $re, $name);
}

sub js_unlike {
	my ($re, $name) = @_;
	local $Test::Builder::Level = $Test::Builder::Level + 1;
	return Test::More::unlike(dashboard_js(), $re, $name);
}

1;
