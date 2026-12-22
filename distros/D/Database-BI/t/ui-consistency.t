use strict;
use warnings;

# The dashboard and the pages it opens behave as one piece of software:
#
#   * every chart, pivot, stats and insights form carries the whole view --
#     joins and their type, combined files, filters, time range, cross-row
#     columns and de-duplication -- through one macro;
#   * a chart of a de-duplicated view counts the rows the table shows;
#   * a chart page says what it is drawn from when that is not the whole file;
#   * the toolbar panels are listed once, and every panel is in that list;
#   * a view can be joined and combined at once, whichever was done first;
#   * the main navigation reaches canvases, the catalog and the file browser
#     from every page.
#
#   prove -l t/ui-consistency.t

use Test::More;
use Test::Mojo;
use lib 't/lib';
use BI::Test::DashboardJs qw(dashboard_js dashboard_page);
use Mojo::DOM;
use Mojo::File;
use Mojo::JSON ();
use Mojo::Util qw(url_escape);
use File::Temp ();

my $data_dir  = Mojo::File->new(File::Temp::tempdir(CLEANUP => 1))->to_string;
my $model_dir = Mojo::File->new(File::Temp::tempdir(CLEANUP => 1))->to_string;

# Row 2 repeats row 1 exactly, so d=1 has something to remove.
Mojo::File->new($data_dir)->child('sales.csv')->spew(
	"id,region,amount\n1,North,10\n1,North,10\n2,South,5\n");
Mojo::File->new($data_dir)->child('more.csv')->spew(
	"id,region,amount\n3,East,7\n");
Mojo::File->new($data_dir)->child('managers.csv')->spew(
	"region,manager\nNorth,Ann\nSouth,Bob\nEast,Cy\n");

my $t = Test::Mojo->new('Database::BI', {
	data_dir  => $data_dir,
	model_dir => $model_dir,
});

my $more = "path:$data_dir/more.csv";

# The forms a dashboard panel submits to draw the current view somewhere else.
my @view_forms = map { "$_-form" }
	qw(graph pie heatmap bar stacked scatter combo treemap histogram wordcloud
	   map pivot stats insights);

subtest 'every view form carries the combined files, filters, range and de-dup' => sub {
	my $url = '/combine?l=table:sales&c=' . url_escape($more)
		. '&f=' . url_escape('region:ne:West') . '&d=1'
		. '&range=last_year&rcol=region';
	my $dom = Mojo::DOM->new($t->get_ok($url)->status_is(200)->tx->res->body);

	for my $id (@view_forms) {
		my $form = $dom->at("form#$id");
		ok($form, "$id is on the page") or next;
		my %has = map { ($_->{name} // '') => $_->{value} } $form->find('input[type=hidden]')->each;
		is($has{l}, 'table:sales', "$id carries l=");
		is($has{c}, $more, "$id carries c=");
		is($has{f}, 'region:ne:West', "$id carries f=");
		is($has{d}, '1', "$id carries d=1");
		is($has{range}, 'last_year', "$id carries range=");
	}
};

subtest 'a joined view carries its join type to every view form' => sub {
	my $url = '/join?l=table:sales&j=' . url_escape("$more|id|id") . '&jtype=inner';
	my $dom = Mojo::DOM->new($t->get_ok($url)->status_is(200)->tx->res->body);
	for my $id (@view_forms) {
		my $in = $dom->at("form#$id input[name=jtype]");
		ok($in && $in->{value} eq 'inner', "$id carries jtype=inner");
	}
};

subtest 'charts, stats and exports honour d=1 like the table does' => sub {
	my $csv = $t->get_ok('/export?l=table:sales&d=1')->status_is(200)->tx->res->body;
	my @lines = grep { length } split /\r?\n/, $csv;
	is(scalar(@lines), 3, 'the export holds a header and two distinct rows');

	# The pie's data array: {"value":N,"label":"North"} in either key order.
	my $north = sub {
		my ($body) = @_;
		my ($json) = $body =~ /const data = (\[.*?\]);/s or return;
		my ($obj)  = grep { /"label":"North"/ } $json =~ /(\{[^}]*\})/g or return;
		my ($v)    = $obj =~ /"value":([\d.]+)/;
		return $v;
	};
	my $plain = $t->get_ok('/pie?l=table:sales&cat=region&val=amount')->status_is(200)->tx->res->body;
	my $dedup = $t->get_ok('/pie?l=table:sales&cat=region&val=amount&d=1')->status_is(200)->tx->res->body;
	is($north->($plain), 20, 'without d=1 North sums both copies');
	is($north->($dedup), 10, 'with d=1 North sums one copy');

	# The SQL push path has to give the same answer as the Perl fold.
	local $ENV{BI_FORCE_PERL_AGG} = 1;
	$dedup = $t->get_ok('/pie?l=table:sales&cat=region&val=amount&d=1')->status_is(200)->tx->res->body;
	is($north->($dedup), 10, 'and so does the Perl fold');
};

subtest 'a chart page names what it is drawn from' => sub {
	my $url = '/bar?l=table:sales&cat=region&val=amount&f=' . url_escape('region:eq:North') . '&d=1';
	my $dom = Mojo::DOM->new($t->get_ok($url)->status_is(200)->tx->res->body);
	my $ctx = $dom->at('#view-context');
	ok($ctx, 'a filtered chart has a Drawn from strip') or return;
	like($ctx->all_text, qr/region:eq:North/, 'it names the filter');
	like($ctx->all_text, qr/duplicates removed/, 'and the de-duplication');

	$dom = Mojo::DOM->new($t->get_ok('/bar?l=table:sales&cat=region&val=amount')->tx->res->body);
	ok(!$dom->at('#view-context'), 'an unfiltered chart has none');
};

subtest 'the toolbar panels are listed once, and the list is complete' => sub {
	my $body = $t->get_ok('/view/sales')->status_is(200)->tx->res->body;
	unlike(dashboard_page($body), qr/\botherPanels\b/, 'no panel keeps its own list of the others');
	my ($list) = dashboard_js() =~ /var BI_PANELS = \[([^\]]*)\]/;
	ok($list, 'BI_PANELS is defined') or return;
	my %listed = map { $_ => 1 } $list =~ /'([^']+)'/g;
	my $dom = Mojo::DOM->new($body);
	my @panels = $dom->find('div.graph-panel[id], div[id$="-panel"].join-panel, div.combine-panel[id], div.export-panel[id], div.save-analysis-panel[id]')
		->map(attr => 'id')->each;
	ok(scalar(@panels) >= 20, 'the page has its panels');
	ok($listed{$_}, "$_ is in BI_PANELS") for @panels;
};

subtest 'every chart, analysis and model button in the toolbar looks the same' => sub {
	my $dom = Mojo::DOM->new($t->get_ok('/view/sales')->status_is(200)->tx->res->body);

	# These are styled on purpose as actions of their own (colour-coded or
	# toggles); every other toolbar button opens a chart, an analysis or a
	# model panel and shares one look.
	my %own_style = map { $_ => 1 } qw(
		btn-copy-link btn-export-open btn-refresh btn-print btn-print-shown btn-print-pdf btn-delete-sel btn-dedup
		btn-add-db btn-combine btn-delta dash-f-apply dash-range-apply chip-remove-range
	);
	my @buttons = grep { ($_->{id} // '') =~ /\Abtn-/ && !$own_style{$_->{id}} }
		$dom->find('div.toolbar button[id]')->each;
	ok(scalar(@buttons) >= 20, 'the toolbar has its buttons');
	for my $b (@buttons) {
		like($b->{class} // '', qr/(?:^|\s)btn-tool(?:\s|$)/, "$b->{id} has the btn-tool class");
	}
	ok($dom->at('#btn-wordcloud.btn-tool'), 'Word cloud is one of them');
	ok($dom->at('#btn-cross-row.btn-tool'), 'and so is Cross-row');

	my $tt = Mojo::File->new('templates/web/en/dashboard.html.tt')->slurp;
	like($tt, qr/<button class="btn-tool btn-ask"/, 'Ask, shown only with an AI key, too');
};

# Print reads the view's rows the way Export saves them, so the two cannot
# drift apart: both take their parameters from biViewParams.  No browser runs
# in the suite, so what is printed is checked as written.
subtest 'A number column can be filtered between two numbers' => sub {
	my $tt = dashboard_js();
	my @numeric = $tt =~ /OPS_NUMERIC\s*=\s*(\[.*?\]\]);/g;
	is(scalar(@numeric), 2, 'the filter row and the Merge / Filter panel each list number operators');
	like($_, qr/\['between',/, 'and between is among them') for @numeric;
	like($tt, qr/function biRangeInputs\(inputs, colType\)/, 'the from and to boxes are typed for the column');
	is(scalar(() = $tt =~ /biRangeInputs\(\[/g), 3,
		'by the filter row and by each panel row, when it is built and when its column changes');
};

subtest 'Print sits to the right of Refresh and prints every row of the view' => sub {
	my $dom = Mojo::DOM->new($t->get_ok('/view/sales')->status_is(200)->tx->res->body);
	my $refresh = $dom->at('#btn-refresh');
	ok($refresh, 'the page has Refresh');
	my $next = $refresh ? $refresh->next : undef;
	is($next ? $next->{id} : undef, 'btn-print', 'Print is the next control');
	like($next ? $next->all_text : '', qr/Print/, 'named Print');
	ok($dom->at('#print-status[role="status"]'), 'with a place to say how it went');

	my $tt = dashboard_js();
	my ($print) = $tt =~ /(\/\/ Print buttons.*?\n\}\(\)\);)/s;
	ok($print, 'the page has the Print script');
	$print //= '';
	like($print, qr/biViewParams\(\)/, 'Print takes the view from biViewParams');
	like($print, qr{fetch\('/export\?'}, 'and reads every row from /export');
	like($print, qr/params\.set\('format', 'json'\)/, 'as JSON');
	like($print, qr/biTableState\(\)/, 'in the columns and order the table shows');
	like($print, qr/biValueComparator\(/, 'sorted as the table sorts');
	like($print, qr/window\.print\(\)/, 'and prints');
	my ($cap) = $print =~ /var PRINT_CONFIRM_ROWS = (\d+);/;
	ok($cap, 'a row count past which Print asks first');
	like($print, qr/rows\.length > PRINT_CONFIRM_ROWS\)\s*\{\s*if \(window\.confirm\(/,
		'it asks before building a table of more rows than that');
	like($print, qr/return pdf\(\);/, 'offering a PDF made by the server');
	like($print, qr/window\.confirm\('Print all .*?\{\s*done\(\);.*?return;\s*\}/s,
		'and a No to both builds nothing and prints nothing');
	my @markup = $print =~ /\.innerHTML\s*=\s*(.+?);\s*$/mg;
	is_deeply(\@markup, ['on && b === text.button ? text.html : labels[i]'],
		'only button labels are set as markup; cells are set as text');
	like($print, qr/biShownRows\(\)/, 'Print shown reads the rows the table shows');
	like($print, qr/params\.set\('format', 'pdf'\)/, 'PDF asks the server for format=pdf');
	my ($export) = $tt =~ /(var params = biViewParams\(\);\s*params\.set\('dir')/;
	ok($export, 'Export takes its parameters from biViewParams too');
	like($tt, qr/function biViewParams\(\) \{.*?\['cs', 'order', 'by', 'lk', 'nolk'\]/s, 'which carries the cross-row and lookup parameters');

	my $layout = Mojo::File->new('templates/web/en/layouts/default.html.tt')->slurp;
	like($layout, qr/\@media screen \{\s*#bi-print \{ display: none; \}/, 'the print table is not shown on screen');
	like($layout, qr/body\.bi-printing > \*:not\(#bi-print\) \{ display: none !important; \}/, 'and nothing else is printed with it');
};

subtest 'the rows Print reads are every row, not one page' => sub {
	my $all = $t->get_ok('/export?format=json&l=table:sales')->status_is(200)->tx->res->json;
	ok(ref $all eq 'ARRAY' && @{$all} > 2, 'the view has some rows');
	my $page = Mojo::DOM->new($t->get_ok('/view/sales?per_page=2')->tx->res->body)->find('#bi-table tbody tr')->size;
	is($page, 2, 'the page shows two');
	cmp_ok(scalar @{$all}, '>', $page, 'Print reads them all');
	my $filtered = $t->get_ok('/export?format=json&l=table:sales&f=' . Mojo::Util::url_escape('region:eq:North'))->tx->res->json;
	ok(@{$filtered} && !(grep { lc($_->{region} // '') ne 'north' } @{$filtered}), 'and only the rows the view filters to');
};

# Measured in Firefox when this was written: with align-items: baseline and no
# common height, the Map button's emoji made it 29px and Merge, Combine, Hide
# duplicates and Totals were 28.6px beside 28px neighbours.  No browser runs
# in the suite, so the rules that line the boxes up are checked as written.
subtest 'controls on a toolbar row share one height and are centred' => sub {
	my $layout = Mojo::File->new('templates/web/en/layouts/default.html.tt')->slurp;
	my ($toolbar) = $layout =~ /^\s*\.toolbar \{([^}]*)\}/m;
	like($toolbar // '', qr/align-items:\s*center/, 'the toolbar centres its row');
	like($layout, qr/\.toolbar > button,\s*\.toolbar > \.lbl-totals \{[^}]*height:\s*1\.75rem/,
		'every toolbar button and the Totals toggle have one height');

	my $tt = Mojo::File->new('templates/web/en/dashboard.html.tt')->slurp;
	like($tt, qr/\.dash-add-filter > select,\s*\.dash-add-filter > input,\s*\.dash-add-filter > button \{[^}]*height:\s*1\.75rem/,
		'and the filter bar uses the same height');
};

# Measured in Firefox: Limit to top, ranked by and Time bucket were 21px
# browser-default controls beside 28px Row, Column and Measure fields, because
# the pivot's field rule did not name the options row.
subtest 'the pivot options row is styled like its dimension fields' => sub {
	my $tt = Mojo::File->new('templates/web/en/dashboard.html.tt')->slurp;
	my ($rule) = $tt =~ /^(  \.pivot-dim-row select,.*?)\{/ms;
	ok($rule, 'the pivot field rule is there') or return;
	like($rule, qr/\.pivot-options-row select/, 'it covers the options row selects');
	like($rule, qr/\.pivot-options-row input\[type="text"\]/, 'its text inputs');
	like($rule, qr/\.pivot-options-row input\[type="number"\]/, 'and its number inputs');
};

# Measured in Firefox: the canvas's Time range bar was 21px browser-default
# controls, the parameter bar 25.4px and Print / Delete canvas 29px beside
# 28px toolbar buttons; card-header buttons were 17.6, 18.6 and 19.2px.
subtest 'canvas bars and card headers share one control height each' => sub {
	my $tt = Mojo::File->new('templates/web/en/canvas.html.tt')->slurp;
	like($tt, qr/\.param-bar input,\s*\.param-bar select,\s*\.param-bar button,\s*\.canvas-toolbar > button,\s*\.canvas-toolbar > \.bm-wrap > button,\s*\.canvas-toolbar \.btn-add-visual \{[^}]*height:\s*1\.75rem/,
		'the toolbar, Time range and parameter bars use the table toolbar height');
	like($tt, qr/\.param-bar select \{/, 'the Time range menus are styled');
	like($tt, qr/\.param-bar \.btn-add-visual \{/, 'and so is its Apply button');
	like($tt, qr/\.visual-edit-btn,\s*\.visual-cs-btn,\s*\.visual-size-select,\s*\.visual-dl-btn \{[^}]*height:\s*1\.25rem/,
		'card-header controls share one height');
};

# Measured in Firefox: the table page's filter bar and pivot fields showed the
# browser's grey (no rule set a background) while panels and the canvas were
# white, with three different border greys.  One rule in the layout now gives
# every field its colours, and components read them from two variables.
subtest 'every dropdown and text field shares one colour' => sub {
	my $layout = Mojo::File->new('templates/web/en/layouts/default.html.tt')->slurp;
	like($layout, qr/--field-bg:\s*#fff;/, 'the field background is defined once');
	like($layout, qr/--field-border:\s*#c0c8e0;/, 'and the field border');

	my ($base) = $layout =~ /^\s*(:where\(select, textarea, input[^\n]*)\{/m;
	ok($base, 'the base field rule is in the layout, on one line') or return;
	unlike($base, qr/\)\s+:not/, 'its :not() chain has no space, so it is not a descendant selector');

	# No component names a field colour of its own any more (the Export panel's
	# green accent border is the one deliberate exception).
	for my $file (qw(layouts/default dashboard canvas)) {
		my $tt = Mojo::File->new("templates/web/en/$file.html.tt")->slurp;
		while ($tt =~ /([^{}]*)\{([^{}]*)\}/g) {
			my ($sel, $body) = ($1, $2);
			next unless $sel =~ /\b(?:select|input|textarea)\b|-select\b|-input\b/;
			next if $sel =~ /export-|btn|button|::before|db-card/;
			ok($body !~ /background(?:-color)?:\s*#(?:fff|222)\b|var\(--(?:card|header)-bg/,
				"$file: no hard-coded field background in '" . ($sel =~ s/\s+/ /gr =~ s/^ //r) . "'")
				if $body =~ /background/;
		}
	}
};

subtest 'the main navigation reaches canvases, the catalog and the browser' => sub {
	for my $page ('/', '/view/sales', '/bar?l=table:sales&cat=region&val=amount', '/catalog') {
		my $dom = Mojo::DOM->new($t->get_ok($page)->status_is(200)->tx->res->body);
		for my $href ('/canvases', '/catalog', '/browse') {
			ok($dom->at(qq{nav.site-nav a[href="$href"]}), "$page links to $href");
		}
	}
};

subtest 'a view joins and combines at once, whichever came first' => sub {
	my $j = 'table:managers|region|region';
	for my $route (qw(join combine)) {
		my $url = "/$route?l=table:sales&j=" . url_escape($j) . '&c=' . url_escape($more);
		my $dom = Mojo::DOM->new($t->get_ok($url)->status_is(200)->tx->res->body);
		my @head = map { $_->all_text } $dom->find('#data-table thead th, table thead th')->each;
		ok((grep { $_ eq 'manager' } @head), "/$route shows the joined column");
		my @rows = $dom->find('table tbody tr')->each;
		ok((grep { $_->all_text =~ /East/ } @rows), "/$route shows the combined rows");
		for my $id (qw(join-form combine-form bar-form)) {
			my %has = map { ($_->{name} // '') => $_->{value} } $dom->find("form#$id input[type=hidden]")->each;
			is($has{j}, $j, "/$route: $id carries j=");
			is($has{c}, $more, "/$route: $id carries c=");
		}
	}
};

subtest 'every chart page that exports SVG and PNG exports PDF too' => sub {
	for my $page (
		[ 'line',      '/graph?l=table:sales&x=region&y=amount',           'chart.pdf' ],
		[ 'bar',       '/bar?l=table:sales&cat=region&val=amount',         'bar_chart.pdf' ],
		[ 'pie',       '/pie?l=table:sales&cat=region&val=amount',         'pie.pdf' ],
		[ 'heatmap',   '/heatmap?l=table:sales&x=region&y=id&val=amount',  'heatmap.pdf' ],
		[ 'scatter',   '/scatter?l=table:sales&x=id&y=amount',             'scatter_chart.pdf' ],
		[ 'stacked',   '/stacked?l=table:sales&cat=region&seg=id',         'stacked_bar.pdf' ],
		[ 'combo',     '/combo?l=table:sales&x=region&bar=amount&line=id', 'combo_chart.pdf' ],
		[ 'treemap',   '/treemap?l=table:sales&group=region&size=amount',  'treemap.pdf' ],
		[ 'histogram', '/histogram?l=table:sales&col=amount',              'histogram.pdf' ],
	) {
		my ($name, $url, $file) = @{$page};
		my $b = $t->get_ok($url)->status_is(200)->tx->res->body;
		like($b, qr/>Export SVG</, "$name: SVG button");
		like($b, qr/>Export PNG</, "$name: PNG button");
		like($b, qr/>Export PDF</, "$name: PDF button");
		like($b, qr/biSaveChartPDF\(drawExportCanvas, '\Q$file\E'\)/, "$name: the PDF is named $file");
		like($b, qr/window\.biSaveChartPDF = /, "$name: the shared PDF writer is on the page");
		like($b, qr/biChartExportClone\(svg\)/, "$name: saved copies keep the fonts on screen");
		unlike($b, qr/serializeToString\(svg\)/, "$name: nothing saves the chart without them");
		like($b, qr/biBrandSvg\((?:clone|root)\)/, "$name: a saved SVG names the program");
		like($b, qr/biSavePNG\(biBrandCanvas\(canvas, 1\), /, "$name: so does a saved PNG");
		like($b, qr/biSaveFile\(new Blob\(\[src\]/, "$name: a saved SVG goes through the Save As helper");
		unlike($b, qr/\.download\s*=\s*'/, "$name: no export makes its own download link");
		like($b, qr/buildPDF\(window\.biBrandCanvas\(canvas, PDF_SCALE\)\)/, "$name: so does a saved PDF");
		like($b, qr{/URI \(' \+ BRAND_URL}, "$name: the PDF links to the distribution");
		like($b, qr{BRAND_URL\s+= 'https://metacpan\.org/dist/Database-BI'}, "$name: on MetaCPAN");
	}
};

subtest 'a canvas card saves its chart as SVG, PNG and PDF' => sub {
	my $id = $t->post_ok('/api/analyses',
		{ 'Content-Type' => 'application/json' },
		Mojo::JSON::encode_json({
			name     => 'Exports',
			datasets => [ { spec => 'table:sales', alias => 'left' } ],
			visuals  => [ { kind => 'bar', encode => { cat => 'region', val => 'amount' }, title => 'T' } ],
		})
	)->status_is(201)->tx->res->json->{id};
	my $b = $t->get_ok("/a/$id")->status_is(200)->tx->res->body;
	for my $fmt (qw(svg png pdf)) {
		like($b, qr/class="visual-dl-btn" data-fmt="$fmt"/, "the card has a $fmt button");
	}
	like($b, qr/window\.biSaveChartPDF = /, 'the shared PDF writer is on the page');
	like($b, qr/\['svg', 'png', 'pdf'\]/, 'a card added without a reload gets the same buttons');
	unlike($b, qr/&#x2B07; Save image/, 'the old one-format card button has gone');
	like($b, qr/biBrandSvg\(cardExportClone\(svg\)\)/, 'a saved SVG names the program');
	like($b, qr/biSavePNG\(biBrandCanvas\(canv, 1\), /, 'so does a saved PNG');
	like($b, qr/biSaveFile\(new Blob/, 'a saved SVG goes through the Save As helper');
	like($b, qr/window\.showSaveFilePicker/, 'which asks where to save when the browser can');
	like($b, qr/window\.biSaveFile = /, 'and is on the page');
	like($b, qr/addCardLegend\(svg\.closest\('\.visual-card'\), clone, box\)/,
		'every saved format carries a pie card its legend');
};

# The whole canvas as one PNG, for a post: drawn in the browser, so only the
# parts are checked here; a Playwright run checked the picture itself.
subtest 'a canvas saves itself as one picture' => sub {
	my $id = $t->post_ok('/api/analyses',
		{ 'Content-Type' => 'application/json' },
		Mojo::JSON::encode_json({
			name     => 'Picture',
			datasets => [ { spec => 'table:sales', alias => 'left' } ],
			visuals  => [ { kind => 'bar', encode => { cat => 'region', val => 'amount' }, title => 'T' } ],
		})
	)->status_is(201)->tx->res->json->{id};
	my $b = $t->get_ok("/a/$id")->status_is(200)->tx->res->body;
	my $dom = Mojo::DOM->new($b);
	my $btn = $dom->at('#btn-image');
	ok($btn, 'the toolbar has Save image');
	is($btn ? $btn->{'data-canvas-name'} : undef, 'Picture', 'which knows the canvas name for the file');
	is($btn ? $btn->{'aria-controls'} : undef, 'image-panel', 'and opens its panel');
	is(join(',', map { $_->{value} } $dom->find('#image-panel input[name="image-size"]')->each),
		'screen,landscape,wide,square', 'which offers the screen size (portrait and landscape), 1200 x 630 and a square');
	ok($dom->at('#image-panel input[value="screen"][checked]'), 'the screen size first');
	like($b, qr/SIZES\s*= \{ wide: \[1200, 630\], square: \[1080, 1080\] \}/, 'the sizes are those');
	like($b, qr/function reflow\(plans, width, height\)/, 'landscape mode deals the cards into columns');
	like($b, qr/ctx\.translate\(plan\.dx \|\| 0, plan\.dy \|\| 0\)/, 'and a moved card is drawn where it was put');
	like($b, qr/kind: 'chart', clone: cardExportClone\(svg\)/, 'a chart is the copy its own PNG saves');
	like($b, qr/window\.biTheme\.asLight\(function \(\) \{\s*return cards\.map/, 'colours are read in the light theme');
	like($b, qr/img\.crossOrigin = 'anonymous'/, 'map tiles are asked for in a form a canvas may keep');
	like($b, qr/leaflet-control-attribution/, 'a map keeps its attribution');
	like($b, qr/biBrandCanvas\(out, scale\)/, 'the picture names the program');
	like($b, qr/biSaveFile\(blob, fileName\(\)\)/, 'and goes through the Save As helper');

	# HTML::D3's multi-series line sets fill: none in a stylesheet, which a
	# saved copy leaves behind: the area under each line came out black.
	like($b, qr/copyStyles\(svg, clone, SHAPE, SHAPE_STYLES\)/, 'saved charts keep the paint of their shapes');
	like($b, qr/SHAPE_STYLES = \['fill', /, 'their fill among it');

	# A recipe's canvas starts with a text card holding its name, which was
	# then in the picture twice; and a plain text card's unseen header left
	# a line above it.
	like($b, qr/withTitle = titleShown\(cards\);/, 'the name heads the picture only when no text card says it');
	like($b, qr/sameWords\(text\.textContent, CANVAS_TITLE\)/, 'compared as words, whatever the spacing or case');
	like($b, qr/parseFloat\(hs\.opacity\) > 0 && hs\.visibility !== 'hidden'/, 'a header that is not seen is not drawn');
	like($b, qr/height = trimBottom\(plans\) \+ PAD/, 'the picture ends below the last content, not the last card');
	like($b, qr/last && p\.ends != null \? Math\.min\(bottom, p\.ends \+ ROOM\) : bottom/,
		'only cards at the bottom holding rows or text are shortened, never past their own end');
	like($b, qr/#bm-panel,\s*#image-panel \{ display: none !important; \}/, 'the panel is not printed');
};

subtest 'the line chart makes room for its rotated labels' => sub {
	my $b = $t->get_ok('/graph?l=table:sales&x=region&y=amount')->status_is(200)->tx->res->body;
	like($b, qr/_drawn = _svg\.getBBox\(\)/, 'the viewport is sized from what was drawn');
	like($b, qr/_svg\.setAttribute\('height',\s+_h\)/, 'and grows downwards for the labels');
	like($b, qr/removeProperty\('border'\)/, "exports leave out the page's frame");
};

done_testing();
