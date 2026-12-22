#!/usr/bin/env perl
# One date reader: the three shapes a cell may be written in (YYYY-MM-DD,
# M/D/YYYY, D-Mon-YYYY) are read the same by the filters, the table's server
# sort, the Time range and the browser's script.
use strict;
use warnings;
use Test::Most;
use Test::Mojo;
use File::Spec;
use Mojo::File qw(path);
use lib 't/lib';
use BI::Test::DashboardJs qw(dashboard_js dashboard_page);
use Database::BI::Util qw(to_iso_date date_text_key);
use Database::BI::Filter;
use Database::BI::Controller::Dashboard;

subtest 'to_iso_date' => sub {
	is to_iso_date('2026-11-06'), '2026-11-06', 'ISO as written';
	is to_iso_date('2026-11-06T09:15:00'), '2026-11-06T09:15:00', 'a timestamp as written';
	is to_iso_date('5/2/2026'), '2026-05-02', 'month first';
	is to_iso_date('15-Jan-2026'), '2026-01-15', 'D-Mon-YYYY';
	is to_iso_date('5-feb-2026'), '2026-02-05', 'any case, one digit day';
	is to_iso_date('15-Foo-2026'), undef, 'not a month';
	is to_iso_date('Jan 15'), undef, 'free text';
	is to_iso_date(undef), undef, 'nothing';
	is to_iso_date(''), undef, 'empty';
	is to_iso_date("\x{661}5-Jan-2026"), undef, 'no other script digits';
};

subtest 'date_text_key' => sub {
	is date_text_key('2026-01-15', 1), 20260115, 'ISO';
	is date_text_key('15-Jan-2026', 1), 20260115, 'D-Mon-YYYY';
	is date_text_key('3/4/2026', 1), 20260304, 'month first';
	is date_text_key('3/4/2026', 0), 20260403, 'day first';
	is date_text_key('2026-01-15T10:00:00', 1), undef, 'a timestamp is not date text';
	is date_text_key('15-Xyz-2026', 1), undef, 'not a month';
};

subtest 'the filters, the sort and Time range read all three' => sub {
	my @rows = map { { d => $_ } } ('15-Jan-2026', '2026-02-01', '3/1/2026', '20-Dec-2025');
	my $f = Database::BI::Filter->parse('d:ge:2026-01-15');
	my @kept = map { $_->{d} } grep { $f->matches($_) } @rows;
	is_deeply [ sort @kept ], [ sort '15-Jan-2026', '2026-02-01', '3/1/2026' ], 'a D-Mon cell is compared as its date';

	my $sorted = Database::BI::Controller::Dashboard::_sort_records(\@rows, 'd', 'asc');
	is_deeply [ map { $_->{d} } @{$sorted} ], [ '20-Dec-2025', '15-Jan-2026', '2026-02-01', '3/1/2026' ], 'sorted as dates, not text';

	is_deeply Database::BI::Controller::Dashboard::_time_columns(['d'], \@rows), ['d'], 'a Time range is offered';
	is_deeply Database::BI::Controller::Dashboard::_time_columns(['d'], [ @rows, { d => 'later' } ]), [], 'not when one cell is not a date';
};

subtest 'the browser script reads the same dates' => sub {
	my $tt = dashboard_js();
	my @copies = $tt =~ m{(/\^\\d\{4\}-\\d\{2\}-\\d\{2\}\$/\.test)}g;
	is scalar @copies, 1, 'the ISO pattern is written once (in biIsDateText)';
	my ($months) = $tt =~ /var BI_DATE_MONTHS = \{(.*?)\};/s or fail 'month table';
	my %js = $months =~ /\b([a-z]{3}):\s*(\d+)/g;
	is scalar(keys %js), 12, 'twelve months';
	for my $name (sort keys %js) {
		my $iso = to_iso_date("7-\u$name-2026");
		is $iso, sprintf('2026-%02d-07', $js{$name}), "$name is month $js{$name} on both sides";
	}
	unlike $tt, qr/dateRE\s*=/, 'biDetectColType has no pattern of its own';
};

done_testing;
