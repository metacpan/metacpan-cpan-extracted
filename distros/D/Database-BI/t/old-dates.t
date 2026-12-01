#!/usr/bin/env perl
# Dates before 1970 and before 1900.  Windows' C library has no mktime or
# localtime before 1970, and macOS gave nothing for 1887, so the library is
# made to fail here as it does there.
#
#   prove -l t/old-dates.t
use strict;
use warnings;
use Test::Most;
use Test::Mojo;
use File::Temp qw(tempdir);
use Mojo::File;
use POSIX ();
use Database::BI::Calc ();
use Database::BI::Util ();

my $mktime = \&POSIX::mktime;
{
	no warnings 'redefine';
	*POSIX::mktime = sub { return $_[5] < 70 ? undef : $mktime->(@_) };
}

sub calc {
	my ($expr, $value) = @_;
	my $calc = Database::BI::Calc->new(expr => $expr, columns => ['d']);
	die $calc->error if $calc->has_error;
	return $calc->evaluate({ d => $value });
}

subtest 'local_epoch and local_wall are inverses, in order' => sub {
	my @days = ([1, 0, -300], [2, 2, -13], [31, 11, 69], [1, 0, 70], [31, 11, 70], [1, 0, 71], [2, 0, 71], [1, 6, 99]);
	my $last;
	for my $d (@days) {
		my ($mday, $mon, $year) = @$d;
		my $e = Database::BI::Util::local_epoch(0, 0, 12, $mday, $mon, $year);
		my @w = Database::BI::Util::local_wall($e);
		is_deeply [ @w[0 .. 5] ], [ 0, 0, 12, $mday, $mon, $year ], "round trip of year @{[ $year + 1900 ]}, $mday/" . ($mon + 1);
		cmp_ok $e, '>', $last, 'later than the one before' if defined $last;
		$last = $e;
	}
	is((Database::BI::Util::local_wall(Database::BI::Util::local_epoch(0, 0, 12, 2, 2, -13)))[6], 3, '2 March 1887 was a Wednesday');
	is((Database::BI::Util::local_wall(Database::BI::Util::local_epoch(0, 0, 12, 31, 11, 69)))[7], 364, 'day of the year');
	my $eve = Database::BI::Util::local_epoch(0, 0, 23, 31, 11, 70);
	is(Database::BI::Util::local_epoch(0, 0, 0, 1, 0, 71) - $eve, 3_600, 'no gap where the C library takes over');
	is_deeply [ (Database::BI::Util::local_wall(Database::BI::Util::local_epoch(0, 0, 12, 0, 0, 1)))[3 .. 5] ],
		[ 31, 11, 0 ], 'day 0 carries back, as in mktime';
};

subtest 'Calc' => sub {
	for my $case (
		[ q{span(d, '1dec')}, '1887-03-02', '1880-01-01' ],
		[ q{span(d, '1c')},   '1887-03-02', '1800-01-01' ],
		[ q{span(d, '1y')},   '1969-12-31', '1969-01-01' ],
		[ q{span(d, '1q')},   '1887-05-02', '1887-04-01' ],
		[ q{span(d, '1mon')}, '1887-05-02', '1887-05-01' ],
		[ q{span(d, '1w')},   '1887-03-02', '1887-02-28' ],
		[ q{span(d, '10d')},  '1969-12-31', '1969-12-22' ],
		[ q{span(d, '1d')},   '1887-03-02T23:59:59', '1887-03-02' ],
		[ q{span(d, '1h')},   '1887-03-02T10:30:00', undef ],
		[ q{weekday(d)},      '1887-03-02', 3 ],
		[ q{week(d)},         '1887-03-02', 9 ],
		[ q{hour(d)},         '1969-07-20T20:17:40', 20 ],
		[ q{minute(d)},       '1969-07-20T20:17:40', 17 ],
	) {
		my ($expr, $in, $want) = @$case;
		# An hour bucket is counted from the epoch, so only its being there
		# is the same in every zone.
		if (!defined $want) { like calc($expr, $in), qr/\A1887-03-02T/, "$expr of $in" }
		else { is calc($expr, $in), $want, "$expr of $in" }
	}
	cmp_ok calc('epoch(d)', '1887-03-02'), '<', calc('epoch(d)', '1969-03-02'), 'epochs keep their order';
};

subtest 'filters, buckets and the time range of a table' => sub {
	my $dir = Mojo::File->new(tempdir(CLEANUP => 1));
	$dir->child('old.csv')->spew("id,day\nA1,1887-03-02\nB2,1969-07-20\nC3,1999-12-31\n");
	my $t = Test::Mojo->new('Database::BI', { data_dir => "$dir", model_dir => tempdir(CLEANUP => 1) });

	$t->get_ok('/view/old?f=day:lt:1900-01-01')->status_is(200)
		->content_like(qr{<td[^>]*>A1</td>})->content_unlike(qr{<td[^>]*>B2</td>});
	$t->get_ok('/view/old?f=day:between:1880-01-01:1969-12-31')->status_is(200)
		->content_like(qr{<td[^>]*>B2</td>})->content_unlike(qr{<td[^>]*>C3</td>});
	$t->get_ok('/view/old?c=' . "decade:span(day,'1dec')")->status_is(200)->content_like(qr{<td[^>]*>1880-01-01</td>})
		->content_unlike(qr{<td[^>]*>\(unparseable\)</td>});
	$t->get_ok('/api/range?l=table:old&col=day')->status_is(200)->content_like(qr/1887-03-02/);
	$t->get_ok('/view/old?range=this_year&rcol=day')->status_is(200)->content_unlike(qr{<td[^>]*>A1</td>});
};

done_testing();
