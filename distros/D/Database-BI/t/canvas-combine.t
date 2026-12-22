use strict;
use warnings;

# A canvas saved from a stacked view -- Combine data, or Browse's Combine
# selected over a folder of reports -- keeps the stacked files in "combines",
# and every card reads them all, not the first file alone.
#
#   prove -l t/canvas-combine.t

use Test::More;
use Test::Mojo;
use Mojo::File;
use Mojo::JSON qw(encode_json decode_json);
use File::Temp ();

my $dir   = Mojo::File->new(File::Temp::tempdir(CLEANUP => 1))->realpath;
my $store = File::Temp::tempdir(CLEANUP => 1);
my $away  = Mojo::File->new(File::Temp::tempdir(CLEANUP => 1))->realpath;

$dir->child('day1.csv')->spew("ip,count,org\n10.0.0.1,5,a\n10.0.0.2,1,a\n");
$dir->child('day2.csv')->spew("ip,count,org\n10.0.0.1,7,b\n");
$dir->child('day3.csv')->spew("ip,count,org,extra\n10.0.0.3,2,b,x\n");
$away->child('far.csv')->spew("ip,count,org\n10.9.9.9,100,z\n");

my @specs = map { 'path:' . $dir->child($_)->to_string } qw(day1.csv day2.csv day3.csv);

sub app_with {
	my (%extra) = @_;
	return Test::Mojo->new('Database::BI', { data_dir => $dir->to_string, model_dir => $store, %extra });
}

# Creates a canvas with one table card and one bar card; returns its id.
sub canvas {
	my ($t, %doc) = @_;
	$t->post_ok('/api/analyses' => { 'Content-Type' => 'application/json' } => encode_json({
		name     => 'stacked',
		datasets => [ { spec => $specs[0], alias => 'left' } ],
		visuals  => [
			{ kind => 'table', encode => {}, title => 'rows' },
			{ kind => 'bar', encode => { cat => 'ip', value => 'count' }, title => 'by ip' },
		],
		%doc,
	}))->status_is(201);
	return $t->tx->res->json->{id};
}

# The table card's rows, as its CSV download gives them, header first.
sub card_rows {
	my ($t, $id) = @_;
	$t->get_ok("/a/$id/visual/0/csv")->status_is(200);
	return [ grep { length } split /\r?\n/, $t->tx->res->body ];
}

subtest 'every stacked file reaches the cards' => sub {
	my $t  = app_with();
	my $id = canvas($t, combines => [ @specs[1, 2] ]);
	my $rows = card_rows($t, $id);
	is(scalar(@$rows), 5, 'four rows from three files, and the header');
	like($rows->[0], qr/\bextra\b/, 'a column only a later file has is there');
	ok((grep { /10\.0\.0\.3/ } @$rows), 'the third file is read');

	$t->get_ok("/a/$id")->status_is(200);
	my $body = $t->tx->res->body;
	like($body, qr/10\.0\.0\.3/, 'the bar card draws a bar for the third file');
};

subtest 'totals are summed across the files' => sub {
	my $t  = app_with();
	my $id = canvas($t, combines => [ @specs[1, 2] ]);
	$t->get_ok("/a/$id")->status_is(200);
	# The bar card's data, as HTML::D3 writes it into the page: objects whose
	# keys come in either order.
	my %total = map { ($_->{label} => $_->{value}) }
		grep { ref $_ eq 'HASH' && defined $_->{label} }
		map { decode_json($_) } $t->tx->res->body =~ /(\{"(?:label|value)":[^{}]*\})/g;
	is($total{'10.0.0.1'}, 12, '5 from the first report and 7 from the second');
	is($total{'10.0.0.3'}, 2, 'the third report counts');
};

subtest 'a canvas without combines reads one file, as before' => sub {
	my $t  = app_with();
	my $id = canvas($t);
	is(scalar(@{ card_rows($t, $id) }), 3, 'the first file alone');
};

subtest 'what is not a source is passed over' => sub {
	my $t  = app_with();
	my $id = canvas($t, combines => [
		'margin:count * 2',	# a calculated field, never a file
		'not a spec',
		{ spec => $specs[1] },	# a hash is not a spec
		'path:' . $dir->child('missing.csv')->to_string,
		$specs[2],
	]);
	my $rows = card_rows($t, $id);
	is(scalar(@$rows), 4, 'the first file and the one good spec');
	ok((grep { /10\.0\.0\.3/ } @$rows), 'the good spec is read');
	ok(!(grep { /10\.0\.0\.1,7/ } @$rows), 'the hash is not read');
};

subtest 'file_roots applies to each stacked file' => sub {
	my $t  = app_with(file_roots => [ $dir->to_string ]);
	my $id = canvas($t, combines => [ 'path:' . $away->child('far.csv')->to_string, $specs[1] ]);
	my $rows = card_rows($t, $id);
	ok(!(grep { /10\.9\.9\.9/ } @$rows), 'a file outside the roots is not read');
	ok((grep { /10\.0\.0\.1,7/ } @$rows), 'a file inside is');
};

subtest 'Save as canvas sends the stacked files' => sub {
	for my $lang (qw(en en-us)) {
		# The dashboard's script is a static file, the same in both languages.
		for my $file ("public/js/dashboard/26-save-canvas.js", "templates/web/$lang/layouts/default.html.tt") {
			my $src = Mojo::File->new($file)->slurp;
			like($src, qr/combines: combines/, "$file saves combines");
			like($src, qr{\^\(\?:path\|table\|url\|redis\|mariadb\):}, "$file keeps only source specs");
		}
	}
};

done_testing();
