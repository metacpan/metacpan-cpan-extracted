#!/usr/bin/env perl

# A zip archive is read as the first file in it that has a known extension:
# TikTok Studio's "download data" gives Overview_<date>_<id>_<name>.zip holding
# one Overview.xlsx, and that archive is opened as it comes, by DataSource, the
# pages and a recipe.  DataSource unpacks it into a folder of its own, so the
# columns keep the order the spreadsheet has.  t/gzip.t does the same for .gz.
#
#   prove -l t/zip.t

use strict;
use warnings;

use Test::Most;
use Test::Mojo;
use File::Spec;
use File::Temp qw(tempdir);
use IO::Compress::Zip qw(zip $ZipError);
use Mojo::Util qw(url_escape);

require Database::BI::Model::DataSource;
my $DS = 'Database::BI::Model::DataSource';

use Readonly;
Readonly my $ARCHIVE => 'Overview_2026-12-20_1798295556_someone';

sub zip_file {
	my ($dir, $name, %members) = @_;
	my $path = File::Spec->catfile($dir, $name);
	my $first = 1;
	for my $member (sort keys %members) {
		my $text = $members{$member};
		zip(\$text => $path, Name => $member, Append => !$first) or die "zip: $ZipError";
		$first = 0;
	}
	return $path;
}

my $csv = "Date,Video Views,Likes\nDecember 20,26,1\nDecember 21,43,0\n";

subtest 'the archive is the table, the member is the data' => sub {
	my $dir = tempdir(CLEANUP => 1);
	zip_file($dir, "$ARCHIVE.zip", 'Overview.csv' => $csv);
	my $src = $DS->new(directory => $dir, table => $ARCHIVE);
	is_deeply($src->columns, [ 'Date', 'Video Views', 'Likes' ], 'columns in the file\'s order');
	is(scalar @{ $src->fetch_all }, 2, 'both rows');
};

subtest 'the first member of a known kind is read' => sub {
	my $dir = tempdir(CLEANUP => 1);
	zip_file($dir, 'two.zip', 'a-readme.txt' => 'hello', 'b.csv' => $csv);
	my $src = $DS->new(directory => $dir, table => 'two');
	is(scalar @{ $src->fetch_all }, 2, 'the readme is passed over');
};

subtest 'name.csv.zip is the table name' => sub {
	my $dir = tempdir(CLEANUP => 1);
	zip_file($dir, 'shop.csv.zip', 'whatever.csv' => $csv);
	my $src = $DS->new(directory => $dir, table => 'shop');
	is(scalar @{ $src->fetch_all }, 2, 'read');
};

subtest 'bad archives say why' => sub {
	my $dir = tempdir(CLEANUP => 1);
	zip_file($dir, 'empty.zip', 'readme.txt' => 'nothing to read');
	throws_ok { $DS->new(directory => $dir, table => 'empty') } qr/holds no file this program can read/, 'no member of a known kind';

	open my $fh, '>', File::Spec->catfile($dir, 'fake.zip') or die $!;
	print {$fh} "this is not a zip file";
	close $fh;
	throws_ok { $DS->new(directory => $dir, table => 'fake') } qr/is not a readable zip file/, 'not a zip';

	no warnings 'once';
	local $Database::BI::Model::DataSource::GZ_MAX_MIB = 0;
	zip_file($dir, 'big.zip', 'big.csv' => $csv);
	throws_ok { $DS->new(directory => $dir, table => 'big') } qr/more than 0 MiB/, 'too big once unpacked';
};

subtest 'pages and a recipe open the archive as it is' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $zip = zip_file($dir, "$ARCHIVE.zip", 'Overview.csv' => $csv);
	my $t   = Test::Mojo->new('Database::BI');
	$t->app->config->{model_dir} = tempdir(CLEANUP => 1);
	$t->app->config->{data_dir}  = tempdir(CLEANUP => 1);

	my $page = $t->ua->get('/open?path=' . url_escape($zip))->result;
	is($page->code, 200, '/open');
	like($page->body, qr/<td[^>]*>43</, 'a value from the archive is on the page');

	my $json = $t->ua->get('/export?format=json&l=path:' . url_escape($zip))->result->json;
	is($json->[1]{'Video Views'}, 43, 'exported');

	my $run = $t->ua->post('/api/recipes/run' => json => {
		recipe => qq(recipe "Zipped"\ndata file "$zip"\nfield rate = Likes / Video_Views\n),
	})->result->json;
	ok($run->{ok}, "a recipe reads the archive") or diag explain $run;
};

subtest 'a zipped table merges with a plain one (Database::Join 0.012.1)' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $zip = zip_file($dir, "$ARCHIVE.zip", 'Overview.csv' => $csv);
	my $days = File::Spec->catfile($dir, 'days.csv');
	open my $fh, '>', $days or die $!;
	print {$fh} "Date,Weekend\nDecember 20,yes\nDecember 21,no\n";
	close $fh;
	my $t = Test::Mojo->new('Database::BI');
	$t->app->config->{model_dir} = tempdir(CLEANUP => 1);
	$t->app->config->{data_dir}  = tempdir(CLEANUP => 1);
	my $rows = $t->ua->get('/export?format=json&l=path:' . url_escape($zip)
		. '&j=' . url_escape("path:$days|Date|Date"))->result->json;
	is(scalar @{$rows}, 2, 'both days kept');
	is_deeply([ map { $_->{Weekend} } @{$rows} ], [ 'yes', 'no' ], 'the plain table\'s column joined on');
	is($rows->[1]{'Video Views'}, 43, 'the zipped table\'s values are there');
};

subtest 'zip#NAME reads the member called NAME' => sub {
	my $dir = tempdir(CLEANUP => 1);
	zip_file($dir, 'three.zip',
		'Table data.csv' => "Title,Views\nA,1\nB,2\nC,3\n",
		'Totals.csv'     => "Date,Views\n2026-12-01,7\n",
		'Chart data.csv' => "Date,Title,Views\n2026-12-01,A,1\n2026-12-02,A,2\n");
	my %rows = ('Table data.csv' => 3, 'table data' => 3, 'Totals.csv' => 1, 'Chart data' => 2);
	for my $member (sort keys %rows) {
		my $src = $DS->new(directory => $dir, table => 'three', internal_table => $member);
		is(scalar @{ $src->fetch_all }, $rows{$member}, "member $member");
	}
	my $first = $DS->new(directory => $dir, table => 'three');
	is_deeply($first->columns, [ 'Date', 'Title', 'Views' ], 'no name: the first member, as before');
	throws_ok { $DS->new(directory => $dir, table => 'three', internal_table => 'Nope.csv') }
		qr/holds no file named "Nope.csv"/, 'a name the archive lacks';

	# Through the app: path:FILE.zip#NAME, and a recipe's  file "FILE.zip" table "NAME".
	my $t = Test::Mojo->new('Database::BI');
	$t->app->config->{model_dir} = tempdir(CLEANUP => 1);
	$t->app->config->{data_dir}  = tempdir(CLEANUP => 1);
	my $zip  = File::Spec->catfile($dir, 'three.zip');
	my $rows = $t->ua->get('/export?format=json&l=' . url_escape("path:$zip#Totals.csv"))->result->json;
	is_deeply([ map { $_->{Views} } @{$rows} ], [7], 'a page opens one member');
	# A recipe string takes backslash escapes (\t is a tab), so a Windows path
	# written with backslashes would not name this file: use forward slashes.
	(my $zip_in_recipe = $zip) =~ s{\\}{/}g;
	my $run = $t->ua->post('/api/recipes/run' => json => {
		recipe => qq(recipe "Members"\ndata file "$zip_in_recipe" table "Chart data.csv"\nfield twice = Views * 2\n),
	})->result->json;
	ok($run->{ok}, 'a recipe names a member') or diag explain $run;
};

subtest 'a canvas join names a column both sides have, as /join does' => sub {
	# The combined YouTube canvas joins three files that all have Views.  The
	# right-hand one was dropped on a canvas, so the figures were not there.
	my $dir = tempdir(CLEANUP => 1);
	for my $pair ([ a => "id,v\n1,10\n2,20\n" ], [ b => "id,v\n1,100\n2,200\n" ]) {
		open my $fh, '>', File::Spec->catfile($dir, "$pair->[0].csv") or die $!;
		print {$fh} $pair->[1];
		close $fh;
	}
	my $t = Test::Mojo->new('Database::BI');
	$t->app->config->{model_dir} = tempdir(CLEANUP => 1);
	$t->app->config->{data_dir}  = tempdir(CLEANUP => 1);
	my $made = $t->ua->post('/api/analyses' => json => {
		name     => 'Joined',
		datasets => [ { alias => 'left', spec => "path:$dir/a.csv" }, { alias => 'j1', spec => "path:$dir/b.csv" } ],
		joins    => [ { right => 'j1', left_key => 'id', right_key => 'id' } ],
		visuals  => [ { kind => 'table', encode => { columns => [ 'id', 'v', 'b.csv.v' ] } } ],
	})->result;
	is($made->code, 201, 'the canvas is saved');
	my $page = $t->ua->get('/a/' . $made->json->{id})->result->body;
	like($page, qr/<td[^>]*>100</, "the right side's v is there as b.csv.v");
	unlike($page, qr/visual-error"[^>]*>[^<]*Column not found/, 'no card says a column is missing');
};

done_testing();
