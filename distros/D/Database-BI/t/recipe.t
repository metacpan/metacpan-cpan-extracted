#!/usr/bin/env perl
use strict;
use warnings;

# Recipes: the language Database::BI::Recipe reads, and what running one does
# through POST /api/recipes/run, the Recipes page, a canvas's Run recipe again
# and script/bi-recipe.  The messages each mistake gives are raised in t/unit.t.
#
#   prove -l t/recipe.t

use Test::More;
use Test::Mojo;
use Mojo::File;
use Mojo::JSON qw(decode_json);
use File::Temp qw(tempdir);
use Database::BI::Recipe;
use Database::BI::Password qw(hash_password);

my $R = 'Database::BI::Recipe';

my $data_dir = Mojo::File->new(tempdir(CLEANUP => 1));
$data_dir->child('sales.csv')->spew(join("\n",
	'id,region,amount,cost',
	'1,North,100,60',
	'2,South,200,150',
	'3,North,300,100',
) . "\n");
$data_dir->child('regions.csv')->spew("code,manager\nNorth,Ann\nSouth,Bob\n");
$data_dir->child('lookups')->make_path->child('managers.csv')->spew("region,manager\nNorth,Ann\nSouth,Bob\n");
my $reports = $data_dir->child('reports')->make_path;
$reports->child('2026-01.csv')->spew("day,sent\n2026-01-01,5\n2026-01-02,7\n");
$reports->child('2026-02.csv')->spew("day,sent\n2026-02-01,3\n");
$reports->child('notes.txt')->spew("not data\n");

sub new_app {
	my (%config) = @_;
	return Test::Mojo->new('Database::BI', {
		data_dir => $data_dir->to_string, model_dir => tempdir(CLEANUP => 1), %config,
	});
}

sub run_ok {
	my ($t, $text, %opt) = @_;
	$t->post_ok('/api/recipes/run' => json => { recipe => $text, %opt });
	return $t->tx->res->json;
}

sub canvas_named {
	my ($t, $name) = @_;
	$t->get_ok('/api/analyses');
	my @ids = map { $_->{id} } grep { $_->{name} eq $name } @{ $t->tx->res->json->{analyses} };
	return @ids;
}

subtest 'reading: lines, notes, indentation and variables' => sub {
	my $r = $R->parse(text => <<"RECIPE", set => { region => 'South' });
# A note, and a blank line, are not read.

recipe "Test"
set region "North"
set folder "/srv/\${region}s"
data table sales
field margin = if(amount > cost,
\t\tamount - cost,
        0)
field price = amount \$\$
canvas "C"
\tbar "By \$region"
\t\tcategory region
\t\twhere region is \$region
RECIPE
	is_deeply [ $r->errors ], [], 'it reads';
	is $r->title, 'Test', 'its name';
	my @items = $r->items;
	is_deeply [ map { $_->{type} } @items ], [qw(data field field canvas)], 'what it does, in order';
	is $items[1]{formula}, 'if(amount > cost, amount - cost, 0)', 'lines indented under a field carry its formula on';
	is $items[2]{formula}, 'amount $', '$$ is a dollar sign';
	my ($card) = @{ $items[3]{cards} };
	is $card->{title}, 'By South', 'a value given to the run wins over the set line';
	is_deeply $card->{filters}, ['region:eq:South'], 'tabs indent as spaces do';

	my ($e) = $R->parse(text => qq{recipe "T"\nset a "\$b"})->errors;
	like $e, qr/\Aline 2: nothing has been set as \$b/, 'a variable used before it is set is a mistake';
	$r = $R->parse(text => qq{recipe "T"\nset a = 'single \$\$quoted'\ndata table sales\nfield f = '\$a'});
	is(($r->items)[1]{formula}, q{'single $quoted'}, 'set takes =, and single quotes hold text as written');

	# A Windows path in double quotes keeps its backslashes, except where one
	# makes an escape; single quotes keep every one.
	my $set = sub { ($R->parse(text => qq{recipe "T"\nset p $_[0]\ndata file "\$p"})->items)[0]{source}{value} };
	is $set->(q{"C:\Users\me\x.csv"}),  q{C:\Users\me\x.csv},  'a backslash that is not an escape is kept';
	is $set->(q{"a\\b \"q\" c\nd"}),  qq{a\\b "q" c\nd},    'and \\\\, \\" and \\n still are';
	is $set->(q{'C:\temp\new.csv'}),   q{C:\temp\new.csv},   'single quotes keep \\t and \\n as written';
};

subtest 'reading: where' => sub {
	my %cases = (
		'where region is North'               => 'region:eq:North',
		'where region = North'                => 'region:eq:North',
		'where region is not North'           => 'region:ne:North',
		'where region != North'               => 'region:ne:North',
		'where region contains "or"'          => 'region:contains:or',
		'where region starts with N'          => 'region:starts:N',
		'where amount < 5'                    => 'amount:lt:5',
		'where amount <= 5'                   => 'amount:le:5',
		'where amount > 5'                    => 'amount:gt:5',
		'where amount >= 5'                   => 'amount:ge:5',
		'where region is empty'               => 'region:empty:',
		'where region is not empty'           => 'region:notempty:',
		'where amount between 1 and 9'        => 'amount:between:1:9',
		'where day between 2026-01-01 and 2026-02-01' => 'day:between:2026-01-01:2026-02-01',
		'where region in North, "South East"' => 'region:in:["North","South East"]',
		'where region is in North'            => 'region:in:["North"]',
		'where region differs from manager'   => 'region:differ:manager',
		'where "Sales Rep" is "is"'           => 'Sales Rep:eq:is',
		'where note is "a:b"'                 => 'note:eq:a:b',
	);
	for my $where (sort keys %cases) {
		my $r = $R->parse(text => qq{recipe "T"\ndata table sales\ncanvas "C"\n  table\n    $where\n});
		is_deeply [ $r->errors ], [], "$where reads";
		is_deeply(($r->items)[1]{cards}[0]{filters}, [ $cases{$where} ], "... as $cases{$where}");
	}
};

subtest 'reading: cards and where they go' => sub {
	my $r = $R->parse(text => <<'RECIPE');
recipe "T"
data table sales
canvas "C"
    text "Title\nsecond line"
        size 20
        bold
        italic
        font georgia
        colour #AA0000
        background #ffffff
        align centre
        framed
    bar "Bars"
        category region
        value rows
        horizontal
        top 5
        width third
    pie
        category region
        width two-thirds
    line
        x id
        y avg of amount
        series region
        width 7
    heatmap
        x region
        y id
        value amount
        measure median
        show values
        width 5
        height 2
    treemap
        group region
        value amount
        colour cost
    map
        place region, id
        add to each place "England"
        size amount
        bounds neighborhood
        heat
        weight amount
        shade amount
        shade color #123456
        popup region, amount
        zoom 4
    table
        columns id, region
        rows 10
    histogram
        column amount
        bins 4
    wordcloud
        column region
        top 20
    scatter
        x amount
        y cost
        encode extra one
        option scheme Blues
RECIPE
	is_deeply [ $r->errors ], [], 'it reads';
	my ($canvas) = grep { $_->{type} eq 'canvas' } $r->items;
	my @c = @{ $canvas->{cards} };
	is_deeply $c[0]{options}, { text => "Title\nsecond line", size => 20, bold => 1, italic => 1, font => 'georgia',
		colour => '#aa0000', background => '#ffffff', align => 'center', plain => 0 }, 'a text card';
	is_deeply $c[1]{encode}, { cat => 'region', value => '__count__' }, 'value rows counts rows';
	is_deeply $c[1]{options}, { orientation => 'horizontal', max_items => 5 }, 'horizontal and top';
	is_deeply $c[2]{encode}, { cat => 'region', value => '__count__' }, 'a pie counts rows unless told';
	is_deeply $c[3]{encode}, { x => 'id', y => 'amount', agg => 'avg', series => 'region' }, 'FUNCTION of COLUMN';
	is $c[4]{encode}{agg}, 'median', 'measure';
	is $c[4]{options}{show_values}, 1, 'show values';
	is_deeply $c[5]{encode}, { group => 'region', value => 'amount', color => 'cost' }, 'a treemap colour is a column';
	is_deeply $c[6]{encode}, { loc => [ 'region', 'id' ], loc_text => 'England', size => 'amount' }, 'a map';
	is_deeply $c[6]{options}, { bounds => 'neighbourhood', heat => 1, weight => 'amount', shade => 'amount',
		shade_color => '#123456', popup => [ 'region', 'amount' ], zoom => 4 }, '... and its options';
	is_deeply $c[7]{encode}, { columns => [ 'id', 'region' ] }, 'a table';
	is $c[8]{options}{bins}, 4, 'bins';
	is $c[9]{options}{topn}, 20, 'a word cloud top';
	is $c[10]{encode}{extra}, 'one', 'encode KEY VALUE';
	is $c[10]{options}{scheme}, 'Blues', 'option KEY VALUE';

	is_deeply [ map { [ @{$_}{qw(x y w h)} ] } @{ $canvas->{layout} } ], [
		[1, 1, 12, 1],		# text: full width, one row
		[1, 2, 4, 3],		# third
		[5, 2, 8, 3],		# two-thirds, beside it
		[1, 5, 7, 3],		# 7 does not fit beside 12: a new row
		[8, 5, 5, 2],
		[1, 8, 6, 3],		# the row below the tallest of the last
		[1, 11, 12, 3],		# a map is full width
		[1, 14, 12, 3],
		[1, 17, 6, 3],
		[7, 17, 6, 3],
		[1, 20, 6, 3],
	], 'cards flow left to right, a new row when one does not fit';
};

subtest 'reading: a map coloured by a column' => sub {
	my $r = $R->parse(text => <<'RECIPE');
recipe "M"
data table sales
canvas "C"
    map "Visitors"
        latitude lat
        longitude lon
        colour kind
        colour rule "person" #2E7D32
        color rule "robot or refused" #c62828
        colour default #757575
RECIPE
	is_deeply [ $r->errors ], [], 'it reads';
	my ($canvas) = grep { $_->{type} eq 'canvas' } $r->items;
	my ($map) = @{ $canvas->{cards} };
	is_deeply $map->{encode}, { lat => 'lat', lon => 'lon', color => 'kind' }, 'the colour is a column';
	is_deeply $map->{options}{color_rules}, [
		{ op => 'eq', val => 'person',           color => '#2e7d32' },
		{ op => 'eq', val => 'robot or refused', color => '#c62828' },
	], 'a rule for each value, in order';
	is $map->{options}{color_default}, '#757575', 'and the colour of the rest';

	for my $bad ('colour rule "person"', 'colour rule "person" green', 'colour default red', 'colour rule "a" #ffffff extra') {
		my $b = $R->parse(text => qq{recipe "M"\ndata table sales\ncanvas "C"\n    map\n        latitude a\n        longitude b\n        $bad\n});
		like(($b->errors)[0] // '', qr/\Aline 7: .*(needs|colour)/, "refused: $bad");
	}
	my $c = $R->parse(text => qq{recipe "M"\ndata table sales\ncanvas "C"\n    bar "B"\n        category region\n        colour rule "x" #ffffff\n});
	like(($c->errors)[0] // '', qr/\Aline 6:/, 'a bar has no colour rules');
};

subtest 'reading: joins, stacks and the data each line uses' => sub {
	my $r = $R->parse(text => <<'RECIPE');
recipe "T"
data table sales
field a = 1
join table regions on region = code
stack file "more.csv"
canvas "C"
    table
data files "reports/*.csv"
export "x.csv" to "/tmp"
RECIPE
	is_deeply [ $r->errors ], [], 'it reads';
	my ($field, $canvas, $export) = grep { $_->{type} ne 'data' } $r->items;
	is scalar @{ $field->{data}{joins} }, 0, 'a field is filed before the join';
	is_deeply [ map { [ $_->{source}{value}, $_->{left}, $_->{right} ] } @{ $canvas->{data}{joins} } ],
		[ [ 'regions', 'region', 'code' ] ], 'the canvas has the join';
	is $canvas->{data}{stacks}[0]{value}, 'more.csv', 'and the stack';
	is $export->{data}{left}{form}, 'files', 'a new data line starts again';
	is scalar @{ $export->{data}{joins} }, 0, '... with no joins';
};

subtest 'a run saves fields and lookups and makes a canvas, through the routes' => sub {
	my $t = new_app();
	my $text = <<'RECIPE';
recipe "Sales"
data table sales
field margin = amount - cost
lookup managers file "lookups/managers.csv" key region column region
canvas "Sales by region"
    text "Sales"
    bar "Margin by region"
        category region
        value sum of margin
    table
        columns region, manager, margin
        where region is North
RECIPE
	my $r = run_ok($t, $text);
	$t->status_is(200);
	is $r->{ok}, 1, 'it ran';
	is_deeply $r->{errors}, [], 'with no mistakes';
	is_deeply $r->{warnings}, [], 'and every card drawn';
	is_deeply [ map { $_->{done} } @{ $r->{steps} } ], [1, 1, 1], 'each step done';

	$t->get_ok('/calc/list?l=table:sales')->json_is('/fields/margin', 'amount - cost');
	$t->get_ok('/lookups/list?l=table:sales')->json_is('/lookups/managers/key', 'region');

	my ($canvas) = @{ $r->{canvases} };
	is $canvas->{created}, 1, 'the canvas is new';
	is $canvas->{url}, "/a/$canvas->{id}", 'with its address';
	$t->get_ok("/api/analyses/$canvas->{id}")
		->json_is('/name', 'Sales by region')
		->json_is('/datasets/0/spec', 'table:sales')
		->json_is('/visuals/0/kind', 'text')
		->json_is('/visuals/1/encode/agg', 'sum')
		->json_is('/visuals/2/filters/0', 'region:eq:North')
		->json_is('/layout/1', { visual => 1, x => 1, y => 2, w => 6, h => 3 })
		->json_is('/recipe/title', 'Sales')
		->json_is('/recipe/text', $text);
	$t->get_ok('/api/analyses')->json_is('/analyses/0/recipe', 'Sales');

	$t->get_ok("/a/$canvas->{id}")->status_is(200);
	my $dom = $t->tx->res->dom;
	like $dom->at('.visual-card[data-visual="2"]')->all_text, qr/Ann/, 'the lookup reaches a card';
	ok !$dom->at('.visual-error'), 'no card fails';
	ok $dom->at('#btn-recipe-again'), 'the canvas offers Run recipe again';

	# Again: the same canvas, in place.
	$text =~ s/sum of margin/avg of margin/;
	$r = run_ok($t, $text);
	is $r->{canvases}[0]{id}, $canvas->{id}, 'running it again keeps the canvas';
	is $r->{canvases}[0]{created}, 0, '... updating it';
	like $r->{steps}[-1]{what}, qr/\AUpdate the canvas/, '... and says so';
	$t->get_ok("/api/analyses/$canvas->{id}")->json_is('/visuals/1/encode/agg', 'avg');
	is scalar(canvas_named($t, 'Sales by region')), 1, 'one canvas of that name';

	# A canvas of the same name that no recipe made is left alone, and so is
	# one another recipe made.
	$t->post_ok('/api/analyses' => json => { name => 'Hand made', datasets => [ { spec => 'table:sales' } ],
		visuals => [ { kind => 'table', encode => {} } ] })->status_is(201);
	my $hand = $t->tx->res->json->{id};
	(my $other = $text) =~ s/canvas "Sales by region"/canvas "Hand made"/;
	run_ok($t, $other);
	is scalar(canvas_named($t, 'Hand made')), 2, 'a canvas no recipe made is not replaced';
	$t->get_ok("/api/analyses/$hand")->json_is('/visuals', [ { kind => 'table', encode => {} } ], '... and keeps what it had');
	(my $renamed = $text) =~ s/recipe "Sales"/recipe "Sales two"/;
	run_ok($t, $renamed);
	is scalar(canvas_named($t, 'Sales by region')), 2, 'another recipe makes its own';

	$t->get_ok('/api/recipes')->status_is(200)
		->json_is('/recipes/0/title', 'Sales')
		->json_is('/recipes/1/title', 'Sales two');
	is scalar @{ $t->tx->res->json->{recipes}[0]{canvases} }, 2, 'a recipe lists every canvas it made';

	$t->get_ok('/recipes')->status_is(200)
		->element_exists('#recipe-text')
		->element_exists('#recipe-check')
		->element_exists('#recipe-run')
		->element_exists('button#recipe-load.btn-tool', 'Load a file looks like Check and Run')
		->element_exists('input#recipe-file[type="file"][hidden]', 'the browser-styled file button is not shown')
		->element_exists('#recipe-cancel + button#recipe-copy.btn-tool[disabled]', 'Copy is after Cancel, off until there is text')
		->element_exists('button#recipe-save.btn-tool[hidden]', 'Save is there, hidden until the box has a change to save')
		->element_exists('nav a#site-nav-recipes[href="/recipes"]')
		->element_exists('#recipe-cancel[hidden]', 'Cancel is there, hidden until a recipe is edited')
		->element_exists('#recipe-editing[hidden]', 'and so is the note saying which')
		->text_like('.rc-stored-item .rc-stored-title', qr/Sales/);
	like $t->tx->res->dom->at('.rc-stored-text')->text, qr/\Arecipe "Sales"/, 'the page holds the recipe to edit or run';
	my $made = $t->tx->res->dom->at('.rc-stored-item a[href^="/a/"]');
	ok $made, 'the page links to the canvas the recipe made';
	like $made->attr('href'), qr{\?back=/recipes\z}, '... which leads back to the Recipes page';
	$t->get_ok($made->attr('href') => { Accept => 'text/html' })->status_is(200);
	my $crumbs = $t->tx->res->dom->find('nav.back-link a')->map('text')->join('|');
	like $crumbs, qr/\|Recipes\z/, 'its breadcrumb is Home, Recipes, not Canvases';
	like $t->tx->res->body, qr{fetch\('/api/recipes/run'}, 'and runs it through the API';

	$t->get_ok("/a/$hand")->status_is(200)->element_exists_not('#btn-recipe-again', 'a hand-made canvas has no recipe to run');
};

subtest 'a dry run changes nothing' => sub {
	my $t = new_app();
	my $r = run_ok($t, qq{recipe "D"\ndata table sales\nfield f = amount * 2\ncanvas "C"\n  table\n}, dry => 1);
	$t->status_is(200);
	is $r->{dry}, 1, 'it was a dry run';
	is_deeply [ map { $_->{done} } @{ $r->{steps} } ], [0, 0], 'nothing done';
	like $r->{steps}[1]{what}, qr/\AMake the canvas "C"/, 'but it says what would be';
	$t->get_ok('/calc/list?l=table:sales')->json_is('/fields', {});
	$t->get_ok('/api/analyses')->json_is('/analyses', []);

	$r = run_ok($t, qq{recipe "D"\ndata table sales\nfield f = (amount}, dry => 1);
	$t->status_is(400);
	like $r->{errors}[0], qr/\Aline 3: the formula for f cannot be read/, 'a formula is checked';
};

subtest 'a mistake or a refusal stops the recipe' => sub {
	my $t = new_app();
	my $r = run_ok($t, qq{recipe "S"\ndata table sales\nfield f = 1\ncanvas "C"\n  pizza\n});
	$t->status_is(400);
	is_deeply $r->{steps}, [], 'a mistake: nothing is done';
	like $r->{errors}[0], qr/\Aline 5: "pizza" is not a kind of card/, 'and it says where';

	$r = run_ok($t, qq{recipe "S"\ndata table sales\nfield f = 1\nlookup x file "lookups/none.csv" key k\nfield g = 2\n});
	$t->status_is(400);
	is_deeply [ map { $_->{done} } @{ $r->{steps} } ], [1, 0], 'the steps before a refusal stay done, and none after';
	$t->get_ok('/calc/list?l=table:sales')->json_is('/fields', { f => 1 });

	$r = run_ok($t, qq{recipe "S"\ndata table sales\ncanvas "C"\n  bar "Typo"\n    category regoin\n});
	$t->status_is(200);
	is $r->{ok}, 1, 'a card that cannot be drawn does not stop it';
	like $r->{warnings}[0], qr/\Aline 4: the card "Typo" cannot be drawn: Column not found: regoin\z/,
		'it is a warning against the card';
};

subtest 'a folder of files' => sub {
	my $t = new_app();
	my $text = qq{recipe "Folder"\nset dir "reports"\ndata files "\$dir/*.csv"\nfield double = sent * 2\n}
		. qq{canvas "Sent"\n  bar\n    category day\n    value sent\n};
	my $r = run_ok($t, $text);
	is $r->{ok}, 1, 'it ran';
	my $id = $r->{canvases}[0]{id};
	my $first = $reports->child('2026-01.csv')->realpath->to_string;
	$t->get_ok("/api/analyses/$id")
		->json_like('/datasets/0/spec', qr/2026-01\.csv\z/)
		->json_like('/combines/0', qr/2026-02\.csv\z/);
	is scalar @{ $t->tx->res->json->{combines} }, 1, 'only data files, not notes.txt';
	$t->get_ok('/calc/list?l=' . Mojo::Util::url_escape("path:$first"))->json_is('/fields/double', 'sent * 2');
	$t->get_ok("/a/$id")->status_is(200);
	like $t->tx->res->body, qr/2026-02-01/, 'every file reaches the card';

	# A new file is in the canvas the next time the recipe runs.
	$reports->child('2026-03.csv')->spew("day,sent\n2026-03-01,9\n");
	$r = run_ok($t, $text);
	is $r->{canvases}[0]{id}, $id, 'the same canvas';
	$t->get_ok("/api/analyses/$id");
	is scalar @{ $t->tx->res->json->{combines} }, 2, 'now with the new file';
	$reports->child('2026-03.csv')->remove;

	$r = run_ok($t, qq{recipe "F"\ndata files "reports/*.json"\nfield f = 1});
	like $r->{errors}[0], qr/\Aline 2: no data file matches .*reports.*\*\.json\z/, 'a pattern that matches nothing';
};

subtest 'joins and stacks reach the canvas and the export' => sub {
	my $out = tempdir(CLEANUP => 1);
	my $t = new_app();
	my $r = run_ok($t, <<"RECIPE");
recipe "J"
data table sales
join table regions on region = code
canvas "Joined"
    table
        columns region, manager
export "joined.csv" to '$out'
    where region is South
    columns region, manager, amount
RECIPE
	is $r->{ok}, 1, 'it ran' or diag explain $r;
	my $id = $r->{canvases}[0]{id};
	$t->get_ok("/api/analyses/$id")
		->json_is('/datasets/1', { spec => 'table:regions', alias => 'j1' })
		->json_is('/joins/0', { right => 'j1', left_key => 'region', right_key => 'code' });
	$t->get_ok("/a/$id");
	like $t->tx->res->dom->at('.visual-card[data-visual="0"]')->all_text, qr/Bob/, 'the join reaches the card';
	my $file = Mojo::File->new($out)->child('joined.csv');
	ok -f $file, 'the export is written';
	# Resolve both sides alike: on Windows the reply is C:\..., realpath C:/...
	is(Mojo::File->new($r->{exports}[0]{saved} // '')->realpath->to_string, $file->realpath->to_string, 'and named');
	is $file->slurp =~ s/\r\n/\n/gr, "region,manager,amount\nSouth,Bob,200\n", 'with its filter and its columns';
};

subtest 'file_roots, export_dirs and the password' => sub {
	my $outside = Mojo::File->new(tempdir(CLEANUP => 1));
	$outside->child('secret.csv')->spew("a\n1\n");
	my $exports = tempdir(CLEANUP => 1);
	my $t = new_app(
		file_roots    => [ $data_dir->to_string, $exports ],
		export_dirs   => [ $exports ],
		password_hash => hash_password('pw', rounds => 10_000),
	);
	$t->post_ok('/api/recipes/run' => json => { recipe => qq{recipe "P"\ndata table sales\nfield f = 1} })
		->status_is(401, 'a recipe needs the password, like any page');
	$t->post_ok('/login' => form => { password => 'pw' })->status_is(302);

	my $r = run_ok($t, qq{recipe "P"\ndata table sales\nfield f = 1\ncanvas "C"\n  table\n});
	is $r->{ok}, 1, 'logged in, every step gets through' or diag explain $r;

	$r = run_ok($t, qq{recipe "P"\ndata file '$outside/secret.csv'\nfield f = 1});
	like $r->{errors}[0], qr/\Aline 2: .*outside/i, 'a file outside file_roots is refused';
	$r = run_ok($t, qq{recipe "P"\ndata files '$outside/*.csv'\nfield f = 1});
	like $r->{errors}[0], qr/no data file matches/, 'and a pattern does not list one';

	$r = run_ok($t, qq{recipe "P"\ndata table sales\nexport "x.csv" to '$data_dir'\n});
	like $r->{errors}[0], qr/\Aline 3: Write x\.csv in /, 'an export outside export_dirs is refused';
	$r = run_ok($t, qq{recipe "P"\ndata table sales\nexport "x.csv" to '$exports'\n});
	is $r->{ok}, 1, 'and one inside is written';
};

subtest 'a canvas keeps only a recipe it can run again' => sub {
	my $t = new_app();
	for my $bad ('text', [], { title => 'T' }, { title => '', text => 'x' }, { title => 'T', text => 'x', set => [] },
			{ title => 'T', text => 'x', set => { a => [] } }) {
		$t->post_ok('/api/analyses' => json => { name => 'X', datasets => [ { spec => 'table:sales' } ], recipe => $bad })
			->status_is(400);
	}
	$t->post_ok('/api/analyses' => json => { name => 'X', datasets => [ { spec => 'table:sales' } ],
		recipe => { title => 'T', text => 'x', set => { a => 1 } } })->status_is(201);
};

subtest 'script/bi-recipe' => sub {
	my $model = tempdir(CLEANUP => 1);
	my $conf = Mojo::File->new(tempdir(CLEANUP => 1))->child('bi.conf');
	$conf->spew("{ data_dir => '$data_dir', model_dir => '$model' }");
	my $recipe = Mojo::File->new(tempdir(CLEANUP => 1))->child('r.recipe');
	$recipe->spew(qq{recipe "CLI"\nset region "North"\ndata table sales\nfield f = amount * 2\ncanvas "From the script"\n  bar\n    category region\n    where region is \$region\n});
	local $ENV{MOJO_CONFIG} = $conf->to_string;
	my $run = sub { my $out = `$^X -Ilib script/bi-recipe @_ 2>&1`; return ($? >> 8, $out) };

	my ($code, $out) = $run->('--dry-run', $recipe);
	is $code, 0, 'a dry run';
	like $out, qr/line 4: Save the calculated field f \[would\]/, 'says what it would do';
	ok !-e "$model/analyses.json" || Mojo::File->new("$model/analyses.json")->slurp !~ /From the script/, 'and makes nothing';

	($code, $out) = $run->('--set', 'region=South', $recipe);
	is $code, 0, 'a run' or diag $out;
	like $out, qr{canvas "From the script": /a/[A-Za-z0-9]+}, 'names the canvas';
	my $store = decode_json(Mojo::File->new("$model/analyses.json")->slurp);
	my ($canvas) = values %$store;
	is_deeply $canvas->{visuals}[0]{filters}, ['region:eq:South'], '--set gives a variable its value';
	is_deeply $canvas->{recipe}{set}, { region => 'South' }, 'and the canvas keeps it, to run again';

	$recipe->spew(qq{recipe "CLI"\ndata table sales\ncanvas "From the script"\n  bar\n    category regoin\n});
	($code, $out) = $run->('-q', $recipe);
	is $code, 3, 'a card that cannot be drawn: 3';
	like $out, qr/line 4: the card "bar" cannot be drawn/, 'and says which';

	$recipe->spew(qq{recipe "CLI"\ndata table nosuch\nfield f = 1\n});
	($code, $out) = $run->($recipe);
	is $code, 1, 'a mistake: 1';
	like $out, qr/line 2: there is no table nosuch/, 'and says what';

	($code) = $run->();
	is $code, 2, 'no file: 2';
	($code) = $run->('--set', 'bad', $recipe);
	is $code, 2, 'a --set without =: 2';
};

# host:path, as a file statement: this computer's own name is the file here, and
# another computer is read over SFTP, which file_roots refuses.
SKIP: {
	skip('host:path is not read on Windows', 1) if $^O eq 'MSWin32' || $^O eq 'cygwin';
	subtest 'file "host:path"' => sub {
		my $t = new_app();
		my $sales = $data_dir->child('sales.csv')->to_string;
		for my $host (qw(localhost 127.0.0.1)) {
			my $r = run_ok($t, qq{recipe "H"\ndata file "$host:$sales"\nfield f = 1\ncanvas "C"\n  table\n});
			is $r->{ok}, 1, "data file $host:path is read" or diag explain $r;
		}
		my $r = run_ok($t, qq{recipe "H"\ndata file "localhost:$data_dir/none.csv"\nfield f = 1});
		like $r->{errors}[0], qr/\Aline 2: there is no file/, 'a file that is not there is reported';

		my $outside = Mojo::File->new(tempdir(CLEANUP => 1));
		$outside->child('secret.csv')->spew("a\n1\n");
		$t = new_app(file_roots => [ $data_dir->to_string ]);
		$r = run_ok($t, qq{recipe "H"\ndata file "localhost:$outside/secret.csv"\nfield f = 1});
		like $r->{errors}[0], qr/\Aline 2: .*outside/i, 'localhost:path obeys file_roots';
		$r = run_ok($t, qq{recipe "H"\ndata file "me\@elsewhere.invalid:/tmp/x.csv"\nfield f = 1});
		like $r->{errors}[0], qr/\Aline 2: there is no file/, 'another computer is refused while file_roots is set';
	};
}


done_testing();
