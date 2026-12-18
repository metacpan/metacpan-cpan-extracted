#!/usr/bin/env perl
# A heatmap's axes are in order, whatever order the rows name them in.

use strict;
use warnings;

use File::Temp qw(tempdir);
use Mojo::File qw(path);
use Mojo::JSON qw(from_json);
use Test::Mojo;
use Test::Most;

my $dir = tempdir(CLEANUP => 1);
path($dir, 'mail.csv')->spurt(<<'CSV');
day,year,month,sent,owner
2026-12-13,2010,Jan,2/1/2026,b
2026-11-10,9,Feb,12/1/2025,a
2026-11-14,100,Mar,1/15/2026,b
CSV

my $t = Test::Mojo->new('Database::BI');
$t->app->config->{data_dir}  = $dir;
$t->app->config->{model_dir} = tempdir(CLEANUP => 1);

# The labels of one axis of the heatmap on a page, in the order drawn
sub labels {
	my ($html, $axis) = @_;
	my ($json) = $html =~ /var data = (\[.*?\]);\s*\n/s;
	my %seen;
	return [ grep { !$seen{$_}++ } map { $_->{$axis} } @{ from_json($json // '[]') } ];
}

my %want = (
	day   => [ '2026-11-10', '2026-11-14', '2026-12-13' ],
	year  => [ '9', '100', '2010' ],
	sent  => [ '12/1/2025', '1/15/2026', '2/1/2026' ],
	month => [ 'Jan', 'Feb', 'Mar' ],
);

# Each column as the x axis, then as the y axis
for my $col (sort keys %want) {
	for my $axis (qw(x y)) {
		my $other = $axis eq 'x' ? 'y' : 'x';
		$t->get_ok("/heatmap?l=table:mail&$axis=$col&$other=owner")->status_is(200);
		is_deeply(labels($t->tx->res->text, $axis), $want{$col}, "heatmap page: $col on $axis");
	}
}

# A time span puts a cell that is not a date in its own bucket, after the dates
path($dir, 'odd.csv')->spurt("day,owner\nsoon,a\n2026-12-13,a\n2026-11-10,b\n");
$t->get_ok('/heatmap?l=table:odd&x=day&y=owner&span=1d')->status_is(200);
is_deeply(labels($t->tx->res->text, 'x'),
	[ '2026-11-10', '2026-12-13', '(unparseable)' ], 'unparseable goes last');

# Dates mixed with other text are not sorted at all
$t->get_ok('/heatmap?l=table:odd&x=day&y=owner')->status_is(200);
is_deeply(labels($t->tx->res->text, 'x'),
	[ 'soon', '2026-12-13', '2026-11-10' ], 'a mixed axis keeps the data order');

# A canvas card draws its own heatmap
$t->post_ok('/api/recipes/run' => json => { recipe => <<'RECIPE' })->status_is(200);
recipe "Order"
data table mail
canvas "Order"
    heatmap "Days"
        x day
        y owner
RECIPE
my ($id) = map { $_->{id} } @{ $t->get_ok('/api/analyses')->tx->res->json->{analyses} };
$t->get_ok("/a/$id")->status_is(200);
is_deeply(labels($t->tx->res->text, 'x'), $want{day}, 'canvas card: day');

# The gates themselves, one case on each side of each
my $ordered = \&Database::BI::Controller::Dashboard::_axis_order;
my @proofs = (
	[ 'no labels',                  [],                           [] ],
	[ 'only the bucket',            ['(unparseable)'],            ['(unparseable)'] ],
	[ 'all numbers',                [ '10', '9', '-1' ],          [ '-1', '9', '10' ] ],
	[ 'one name among numbers',     [ '10', 'x', '9' ],           [ '10', 'x', '9' ] ],
	[ 'bare months with days',      [ '2026-12-01', '2026-11' ],  [ '2026-11', '2026-12-01' ] ],
	[ 'a number among dates',       [ '2026-12-01', '5' ],        [ '2026-12-01', '5' ] ],
	[ 'unsorted keeps the bucket',  [ '(unparseable)', 'b', 'a' ], [ '(unparseable)', 'b', 'a' ] ],
);
is_deeply($ordered->($_->[1]), $_->[2], "order: $_->[0]") for @proofs;

# A row adds to both axes or to neither; a pair no row had is 0
my ($x, $y) = Database::BI::Controller::Dashboard::_heatmap_axes(
	[ { a => '2', b => 'q' }, { a => '', b => 'r' }, { a => '3' }, { a => '1', b => 'p' } ], 'a', 'b');
is_deeply([ $x, $y ], [ [ '1', '2' ], [ 'q', 'p' ] ], 'a row lacking either cell adds no label');
is_deeply(
	Database::BI::Controller::Dashboard::_heatmap_triples([ { a => '1', b => 'p', value => 7 } ], 'a', 'b', $x, $y),
	[ [ '1', 'q', 0 ], [ '1', 'p', 7 ], [ '2', 'q', 0 ], [ '2', 'p', 0 ] ],
	'every pair is a cell');

# Digits of another script are not a date: they once became 0000-00-00
for my $cell ("\x{661}/\x{661}/\x{662}\x{660}\x{662}\x{666}", "\x{ff12}\x{ff10}\x{ff12}\x{ff16}-01-01") {
	is(Database::BI::Controller::Dashboard::_to_iso_date($cell), undef, 'not a date: ' . sprintf('U+%04X...', ord $cell));
}

done_testing();
