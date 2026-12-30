use strict;
use warnings;
use Test::Most;
use Test::Mojo;
use Database::BI::Util qw(month_label);

# month_label: a YYYY-MM-DD bucket is written "Aug 2025", anything else is left.
is(month_label('2025-08-01'), 'Aug 2025', 'a month start');
is(month_label('2025-12-31'), 'Dec 2025', 'any day of a month');
is(month_label('2026-01-05T10:00'), 'Jan 2026', 'a timestamp');
is(month_label('2026-01-05 10:00'), 'Jan 2026', 'a timestamp with a space');
is(month_label('2026-13-01'), '2026-13-01', 'no month 13');
is(month_label('2026-00-01'), '2026-00-01', 'no month 0');
is(month_label('Other'), 'Other', 'text is as written');
is(month_label('2025-08'), '2025-08', 'a month with no day is as written');
is(month_label("\x{663}\x{660}25-08-01"), "\x{663}\x{660}25-08-01", 'non-ASCII digits are not a date');
is(month_label(''), '', 'empty');
is(month_label(undef), undef, 'undef');
is(month_label('2000-01-01', 1), 'Jan', 'the name alone');
is(month_label('2025-12-20', 1), 'Dec', 'the name alone, any day');
is(month_label('Other', 1), 'Other', 'the name alone leaves text');

# Dashboard::_bar_labels
require Database::BI::Controller::Dashboard;
my $bars = [ ['2025-08-01', 3], ['2025-12-01', 53], ['Other', 1] ];
is_deeply(Database::BI::Controller::Dashboard::_bar_labels($bars, 'month'),
	[ ['Aug 2025', 3], ['Dec 2025', 53], ['Other', 1] ], 'labels month');
is_deeply(Database::BI::Controller::Dashboard::_bar_labels($bars, 'MONTH')->[0], ['Aug 2025', 3], 'case does not count');
is(Database::BI::Controller::Dashboard::_bar_labels($bars, ''), $bars, 'no setting leaves the bars');
is(Database::BI::Controller::Dashboard::_bar_labels($bars, undef), $bars, 'undef leaves the bars');
is(Database::BI::Controller::Dashboard::_bar_labels($bars, 'week'), $bars, 'another word leaves the bars');

is_deeply(Database::BI::Controller::Dashboard::_bar_labels($bars, 'month-name')->[0], ['Aug', 3], 'labels month-name');
is(Database::BI::Controller::Dashboard::_month_labels('month'), 0, 'month asks for the year too');
is(Database::BI::Controller::Dashboard::_month_labels('MONTH-NAME'), 1, 'month-name asks for the name alone');
is(Database::BI::Controller::Dashboard::_month_labels('year'), undef, 'anything else is nothing');
is(Database::BI::Controller::Dashboard::_month_labels([]), undef, 'a reference is nothing');
is(Database::BI::Controller::Dashboard::_month_labels(undef), undef, 'undef is nothing');

# The /bar page: ordered on the dates, written as months.
use File::Temp qw(tempdir);
use Mojo::File;
my $dir = tempdir(CLEANUP => 1);
Mojo::File->new($dir, 'ev.csv')->spurt(join('', map { "$_\n" }
	'id,day', '1,2026-02-10', '2,2025-12-03', '3,2025-12-20', '4,2026-01-04'));
my $t = Test::Mojo->new('Database::BI');
$t->app->config->{data_dir}  = $dir;
$t->app->config->{model_dir} = tempdir(CLEANUP => 1);
my $l = 'table:ev&c=m:span(day,%271mon%27)&cat=m&val=__count__';
my $plain = $t->get_ok("/bar?l=$l")->tx->res->body;
my $nice  = $t->get_ok("/bar?l=$l&labels=month")->tx->res->body;
like($plain, qr/2025-12-01/, 'without labels, ISO');
unlike($plain, qr/Dec 2025/, 'without labels, no month name');
like($nice, qr/Dec 2025/, 'with labels=month, a month name');
unlike($nice, qr/2025-12-01/, 'with labels=month, no ISO');
ok(index($nice, 'Dec 2025') < index($nice, 'Jan 2026') && index($nice, 'Jan 2026') < index($nice, 'Feb 2026'), 'still in date order');
my $own = $t->get_ok("/bar?l=$l&labels=month&bar_order=Feb+2026&bar_order=Dec+2025")->tx->res->body;
ok(index($own, 'Feb 2026') < index($own, 'Dec 2025') && index($own, 'Dec 2025') < index($own, 'Jan 2026'), 'bar_order= puts those first, the rest after');

# A recipe's line card: labels, colours and a series; two years on one axis.
use Database::BI::Recipe;
my $R = 'Database::BI::Recipe';
my $r = $R->parse(text => <<'RECIPE');
recipe "T"
data table two
canvas "C"
    line "Two years"
        x moy
        y count of band
        series period
        labels month-name
        colours #E6B800, #1f6fd0
    bar "Months"
        category m
        labels month
RECIPE
is_deeply([ $r->errors ], [], 'the recipe reads');
my ($canvas) = grep { $_->{type} eq 'canvas' } $r->items;
is_deeply($canvas->{cards}[0]{options}, { labels => 'month-name', colours => ['#e6b800', '#1f6fd0'] }, 'a line card keeps both');
is($canvas->{cards}[1]{options}{labels}, 'month', 'a bar card keeps labels');
for my $bad ("labels week", "labels month-name\n        colours red", "labels month\n        colours #fff") {
	my $x = $R->parse(text => "recipe \"T\"\ndata table two\ncanvas \"C\"\n    line\n        x a\n        y b\n        $bad\n");
	ok(scalar($x->errors), "refused: $bad");
}
my $x = $R->parse(text => "recipe \"T\"\ndata table two\ncanvas \"C\"\n    pie\n        category a\n        colours #ffffff\n");
ok(scalar($x->errors), 'colours is for a line');

my $n = $R->parse(text => "recipe \"T\"\ndata table two\ncanvas \"C\"\n    bar\n        category a\n        no axis title\n");
is_deeply([ $n->errors ], [], 'no axis title reads');
is((grep { $_->{type} eq 'canvas' } $n->items)[0]{cards}[0]{options}{no_x_label}, 1, 'and is kept on the bar card');
$n = $R->parse(text => "recipe \"T\"\ndata table two\ncanvas \"C\"\n    pie\n        category a\n        no axis title\n");
ok(scalar($n->errors), 'no axis title is for a bar');

is_deeply(Database::BI::Controller::Dashboard::_bar_order([['Wed',1],['Mon',2],['Zed',3],['Tue',4]], ['Mon','Tue','Wed']),
	[['Mon',2],['Tue',4],['Wed',1],['Zed',3]], 'order puts the named bars first, the rest after');
is_deeply(Database::BI::Controller::Dashboard::_bar_order([['b',1],['a',2]], []), [['b',1],['a',2]], 'no list leaves them');
$n = $R->parse(text => "recipe \"T\"\ndata table two\ncanvas \"C\"\n    bar\n        category a\n        order Mon, \"Late night\", Tue\n");
is_deeply([ $n->errors ], [], 'order reads');
is_deeply((grep { $_->{type} eq 'canvas' } $n->items)[0]{cards}[0]{options}{order}, ['Mon','Late night','Tue'], 'and keeps the list');

# A canvas line card with a series that starts late: the axis still runs Jan to Dec.
SKIP: {
	skip 'HTML::D3 before x_domain and colours (0.35)', 4
		unless eval { HTML::D3->VERSION(0.35); 1 } || do {
			require HTML::D3;
			(HTML::D3->new->render_multi_series_line_chart_snippet(
				[ { name => 'a', data => [ { label => 'x', value => 1 } ] } ], { colours => ['#123456'] })->{html}) =~ /#123456/ };
	my $cv = Test::Mojo->new('Database::BI');
	$cv->app->config->{data_dir}  = $dir;
	$cv->app->config->{model_dir} = tempdir(CLEANUP => 1);
	Mojo::File->new($dir, 'two.csv')->spurt(join('', map { "$_\n" }
		'id,moy,period', '1,2000-11-01,Last year', '2,2000-12-01,Last year', '3,2000-01-01,This year',
		'4,2000-11-01,This year', '5,2000-12-01,This year', '6,2000-12-01,This year'));
	my $run = $cv->post_ok('/api/recipes/run' => json => { recipe => <<'RECIPE' })->tx->res->json;
recipe "Two years"
data table two
canvas "Two"
    line "Years"
        x moy
        y count of id
        series period
        labels month-name
        colours #e6b800, #1f6fd0
RECIPE
	ok($run->{ok}, 'the recipe runs') or diag explain $run;
	my ($id) = map { $_->{id} } grep { $_->{name} eq 'Two' } @{ $cv->get_ok('/api/analyses')->tx->res->json->{analyses} };
	my $page = $cv->get_ok("/a/$id")->tx->res->body;
	like($page, qr/var allLabels\s*=\s*\["Jan","Nov","Dec"\]/, 'the axis is in date order, though the first series lacks Jan');
	like($page, qr/scaleOrdinal\(\["#e6b800","#1f6fd0"\]\)/, 'last year yellow, this year blue');
	unlike($page, qr/2000-11-01/, 'no ISO dates drawn');
}

done_testing;
