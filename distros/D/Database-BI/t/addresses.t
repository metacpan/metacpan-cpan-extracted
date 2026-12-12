#!/usr/bin/env perl
use strict;
use warnings;

use Test::Most;
use Test::Mojo;
use File::Temp qw(tempdir);
use IO::Compress::Gzip qw(gzip $GzipError);
use Mojo::File;
use Mojo::JSON qw(decode_json);

use Database::BI::Addresses;

# ---------------------------------------------------------------------------
# Address lookups: where an IP address is, from a file of address ranges
# (Database::BI::Addresses), the route that writes a lookup file from a
# column of addresses (POST /lookups/addresses), and the recipe statement
# that sends it (addresses "lookups/FILE.csv" from COLUMN).
#
#   prove -l t/addresses.t
# ---------------------------------------------------------------------------

my $dir = Mojo::File->new(tempdir(CLEANUP => 1));

# A city file as DB-IP writes it: no header, first and last address, then
# continent, country, region, city, latitude, longitude.  Sorted, IPv4 first.
my $CITY = join '', map { "$_\n" }
	'0.0.0.0,0.255.255.255,ZZ,ZZ,,,0,0',
	'192.0.2.0,192.0.2.127,EU,GB,England,"London, City of",51.5,-0.12',
	'192.0.2.128,192.0.2.255,EU,FR,IDF,Paris,48.8,2.3',
	'198.51.100.0,198.51.100.255,NA,US,California,"Santa Clara",37.3,-121.9',
	'2001:db8::,2001:db8::ffff,EU,DE,Hesse,Frankfurt,50.1,8.7';
my $city = $dir->child('city.csv.gz');
gzip(\$CITY => $city->to_string) or BAIL_OUT("gzip: $GzipError");

# An owner file with a header line and a gap (203.0.113.x is in no range).
my $owners = $dir->child('owners.csv');
$owners->spew("first,last,asn,owner\n192.0.2.0,192.0.2.255,64500,\"Example, Inc.\"\n198.51.100.0,198.51.100.255,64501,Docs Ltd\n");

my @CITY_COLS = qw(- country region city latitude longitude);

subtest 'is_address reads addresses, and nothing else' => sub {
	ok(Database::BI::Addresses->is_address($_), "$_ is an address")
		for qw(192.0.2.7 0.0.0.0 255.255.255.255 2001:db8::1 ::1 ::ffff:192.0.2.7);
	ok(!Database::BI::Addresses->is_address($_), "'$_' is not an address")
		for ('', ' 192.0.2.7', '192.0.2', '192.0.2.256', '10.0.0.01', '1.2.3.4.5', 'example.com', 'gggg::1', "192.0.2.7\n");
	ok(!Database::BI::Addresses->is_address(undef), 'undef is not an address');
};

subtest 'a gzipped file with no header, its columns named' => sub {
	my $r = Database::BI::Addresses->match(
		addresses => [ qw(192.0.2.7 192.0.2.200 198.51.100.1 2001:db8::5 203.0.113.9 nonsense) ],
		file      => $city->to_string,
		columns   => \@CITY_COLS,
	);
	is_deeply $r->{columns}, [qw(country region city latitude longitude)], 'a - leaves the continent out';
	is_deeply $r->{found}{'192.0.2.7'}, [ 'GB', 'England', 'London, City of', '51.5', '-0.12' ], 'a quoted comma is one value';
	is $r->{found}{'192.0.2.200'}[0], 'FR', 'the second half of a /24 is its own range';
	is $r->{found}{'198.51.100.1'}[2], 'Santa Clara', 'IPv4';
	is $r->{found}{'2001:db8::5'}[2], 'Frankfurt', 'and IPv6';
	ok !exists $r->{found}{'203.0.113.9'}, 'an address in no range is left out';
	ok !exists $r->{found}{nonsense}, 'and so is text that is not an address';
	ok $r->{read} > 0, 'the file was read';
};

subtest 'a file with a header names its own columns' => sub {
	my $r = Database::BI::Addresses->match(addresses => [ qw(192.0.2.7 203.0.113.9) ], file => $owners->to_string);
	is_deeply $r->{columns}, [qw(asn owner)], 'the header, after the two addresses';
	is_deeply $r->{found}{'192.0.2.7'}, [ '64500', 'Example, Inc.' ], 'its values';
	ok !exists $r->{found}{'203.0.113.9'}, 'an address in a gap has none';
};

subtest 'two spellings of one IPv6 address both get the answer' => sub {
	my $r = Database::BI::Addresses->match(
		addresses => [ '2001:db8::5', '2001:0db8:0:0:0:0:0:5' ], file => $city->to_string, columns => \@CITY_COLS);
	is $r->{found}{'2001:db8::5'}[1], 'Hesse', 'the short form';
	is $r->{found}{'2001:0db8:0:0:0:0:0:5'}[1], 'Hesse', 'and the long form';
};

subtest 'reading stops once every address is found' => sub {
	my $r = Database::BI::Addresses->match(addresses => ['192.0.2.7'], file => $city->to_string, columns => \@CITY_COLS);
	is $r->{read}, 2, 'two lines read of five';
};

subtest 'answers are remembered until the file changes' => sub {
	my $cache = tempdir(CLEANUP => 1);
	my %args = (addresses => [ qw(192.0.2.7 203.0.113.9) ], file => $owners->to_string, cache_dir => $cache);
	my $first = Database::BI::Addresses->match(%args);
	ok $first->{read} > 0, 'the first time, the file is read';
	my $again = Database::BI::Addresses->match(%args);
	is $again->{read}, 0, 'the second time, nothing is read';
	is_deeply $again->{found}, $first->{found}, 'and the answers are the same, a miss included';

	my $more = Database::BI::Addresses->match(%args, addresses => [ qw(192.0.2.7 198.51.100.4) ]);
	ok $more->{read} > 0, 'a new address is looked for';
	is $more->{found}{'198.51.100.4'}[1], 'Docs Ltd', 'and found';

	my $copy = $dir->child('moved.csv');
	$copy->spew($owners->slurp);
	my %two = (%args, file => $copy->to_string);
	Database::BI::Addresses->match(%two);
	$copy->spew("first,last,asn,owner\n192.0.2.0,192.0.2.255,64999,Moved Ltd\n");
	utime time + 10, time + 10, $copy->to_string;
	my $changed = Database::BI::Addresses->match(%two);
	ok $changed->{read} > 0, 'a changed file is read again';
	is $changed->{found}{'192.0.2.7'}[1], 'Moved Ltd', 'and its new answer given';
};

subtest 'what cannot be read is said' => sub {
	throws_ok { Database::BI::Addresses->match(addresses => ['192.0.2.7'], file => "$dir/none.csv") }
		qr/cannot read .*none\.csv/, 'a missing file';
	my $plain = $dir->child('plain.csv');
	$plain->spew("192.0.2.0,192.0.2.255,GB\n");
	throws_ok { Database::BI::Addresses->match(addresses => ['192.0.2.7'], file => $plain->to_string) }
		qr/no header line: name its columns/, 'no header and no columns';
	my $words = $dir->child('words.csv');
	$words->spew("a,b,c\nx,y,z\n");
	throws_ok { Database::BI::Addresses->match(addresses => ['192.0.2.7'], file => $words->to_string) }
		qr/holds no address ranges/, 'a file of no ranges';
	throws_ok { Database::BI::Addresses->match(addresses => ['192.0.2.7'], file => $plain->to_string, columns => ['a b']) }
		qr/must be names: "a b"/, 'a column name with a space';
	throws_ok {
		Database::BI::Addresses->match(addresses => [ map { join '.', 10, $_ >> 16, ($_ >> 8) & 255, $_ & 255 } 0 .. 100_000 ],
			file => $plain->to_string, columns => ['c'])
	} qr/at most 100000 addresses/, 'too many addresses';
};

# ---------------------------------------------------------------------------
# The route
# ---------------------------------------------------------------------------

my $data  = Mojo::File->new(tempdir(CLEANUP => 1));
my $model = tempdir(CLEANUP => 1);
$data->child('hits.csv')->spew("id,ip,count\n1,192.0.2.7,3\n2,198.51.100.9,4\n3,not-an-ip,1\n4,203.0.113.9,2\n5, 192.0.2.7 ,1\n");
$data->child('words.csv')->spew("id,word\n1,apple\n");
my $t = Test::Mojo->new('Database::BI', { data_dir => $data->to_string, model_dir => $model });
$t->app->log->level('fatal');

my %BUILD = (
	l => 'table:hits', col => 'ip', file => 'lookups/places.csv',
	ranges => [ $city->to_string, "$dir/own*.csv" ], columns => [ join(',', @CITY_COLS), '' ],
);
my $places = $data->child('lookups', 'places.csv');

subtest 'the route writes a lookup file of every address' => sub {
	$t->post_ok('/lookups/addresses' => form => { %BUILD, dry => 1 })->status_is(200)->json_is('/dry', 1);
	ok !-e $places, 'a dry run writes nothing';

	$t->post_ok('/lookups/addresses' => form => \%BUILD)->status_is(200)
		->json_is('/file', 'lookups/places.csv')
		->json_is('/columns', [qw(ip country region city latitude longitude asn owner)])
		->json_is('/rows', 3)->json_is('/placed', 2)->json_is('/not_addresses', 1);
	my @lines = split /\r?\n/, $places->slurp;
	is $lines[0], 'ip,country,region,city,latitude,longitude,asn,owner', 'the header';
	is $lines[1], '192.0.2.7,GB,England,"London, City of",51.5,-0.12,64500,"Example, Inc."', 'an address in both files';
	like $lines[2], qr/\A198\.51\.100\.9,US,California,Santa Clara,.*,64501,Docs Ltd\z/, 'the last match of a pattern is read';
	is $lines[3], '203.0.113.9,,,,,,,', 'an address in no range has empty columns';
	is scalar(@lines), 4, 'one row an address, spaces trimmed, text left out';

	$t->post_ok('/lookups/save' => form => { l => 'table:hits', name => 'places', file => 'lookups/places.csv', key => 'ip' })
		->status_is(200);
	$t->get_ok('/export?l=table:hits&format=json')->status_is(200)
		->json_is('/0/city', 'London, City of')->json_is('/1/owner', 'Docs Ltd');

	$t->post_ok('/lookups/addresses' => form => { %BUILD, key => 'address' })->status_is(200)
		->json_is('/columns/0', 'address', 'key= names the key column');
	$t->post_ok('/lookups/addresses' => form => \%BUILD)->status_is(200, 'a file it made may be made again');
	my $store = decode_json(Mojo::File->new($model, 'models.json')->slurp);
	is $store->{address_files}{'lookups/places.csv'}{col}, 'ip', 'the store records the file it made';
};

subtest 'the route refuses what it must not do' => sub {
	# A temporary folder of its own: the data folder is a temporary folder
	# made directly in the system's, where ../places.csv may be written.
	local $ENV{TMPDIR} = tempdir(CLEANUP => 1);
	my $post = sub { $t->post_ok('/lookups/addresses' => form => { %BUILD, @_ }) };
	$post->(l => '')->status_is(400)->json_is('/error', 'l= required');
	$post->(col => '')->status_is(400)->json_like('/error', qr/col= names/);
	$post->(ranges => [])->status_is(400)->json_like('/error', qr/at least one file/);
	$post->(key => '1x')->status_is(400);
	for my $where ('places.csv', 'lookups/places.txt', '../places.csv', 'lookups/sub/places.csv', '/tmp/lookups/places.csv', 'lookups/.places.csv') {
		$post->(file => $where)->status_is(400)->json_like('/error', qr/lookups folder or in the temporary folder \(\$TMPDIR\), as a \.csv file/, "not $where");
	}
	$data->child('lookups', 'mine.csv')->spew("ip,city\n192.0.2.7,Home\n");
	$post->(file => 'lookups/mine.csv')->status_is(403)->json_like('/error', qr/was not made from addresses here/);
	is $data->child('lookups', 'mine.csv')->slurp, "ip,city\n192.0.2.7,Home\n", 'a reader\'s own lookup is left alone';
	$post->(ranges => ["$dir/nothing*.csv"])->status_is(400)->json_like('/error', qr/No file of address ranges/);
	$post->(col => 'nosuch')->status_is(400)->json_like('/error', qr/no column "nosuch"/);
	$post->(col => 'count')->status_is(400)->json_like('/error', qr/holds no IP addresses/);
	$post->(columns => [ 'country,owner', '' ])->status_is(400)->json_like('/error', qr/Two columns would be called "owner"/);
	$post->(columns => [ '' , '' ], ranges => [ "$dir/plain.csv" ])->status_is(400)->json_like('/error', qr/no header line/);

	my $roots = Test::Mojo->new('Database::BI', {
		data_dir => $data->to_string, model_dir => tempdir(CLEANUP => 1), file_roots => [ $data->to_string ],
	});
	$roots->app->log->level('fatal');
	$roots->post_ok('/lookups/addresses' => form => \%BUILD)->status_is(403, 'a ranges file outside file_roots');
};

# ---------------------------------------------------------------------------
# The recipe
# ---------------------------------------------------------------------------

subtest 'a recipe reads the statement' => sub {
	require Database::BI::Recipe;
	my $r = Database::BI::Recipe->parse(text => <<"RECIPE");
recipe "Places"
data table hits
addresses "lookups/places.csv" from ip
    ranges '$city' columns -, country, region, city, latitude, longitude
    ranges '$owners'
    key address
lookup places file "lookups/places.csv" key address column ip
RECIPE
	is_deeply [ $r->errors ], [], 'no mistakes';
	my ($item) = grep { $_->{type} eq 'addresses' } $r->items;
	is $item->{column}, 'ip', 'the column';
	is $item->{key}, 'address', 'the key';
	is_deeply $item->{ranges}, [
		{ file => "$city", columns => [ @CITY_COLS ] },
		{ file => "$owners", columns => undef },
	], 'each ranges file, with its columns when named';

	my $first = sub { (Database::BI::Recipe->parse(text => qq{recipe "R"\ndata table hits\n$_[0]})->errors)[0] // '' };
	like $first->('addresses "x.csv" ip'), qr/write addresses "lookups\/FILE\.csv" \(or "\$TMPDIR\/FILE\.csv"\) from COLUMN/, 'from is needed';
	like $first->('addresses "x.csv" from ip'), qr/write addresses/, 'and a ranges line';
	like $first->(qq{addresses "x.csv" from ip\n    cheese 1}), qr/a line is ranges "FILE"/, 'other lines are refused';
	like $first->(qq{addresses "x.csv" from ip\n    ranges "a"\n        columns}), qr/columns needs a list/, 'columns needs names';
	like $first->(qq{addresses "x.csv" from ip\n    ranges "a" cheese}), qr/"cheese" is not a setting here/, 'ranges takes columns only';
	like $first->(qq{addresses "x.csv" from ip\n    ranges "a"\n    key 1x}), qr/"1x" is not a name/, 'key is a name';
	like((Database::BI::Recipe->parse(text => qq{recipe "R"\naddresses "x.csv" from ip\n    ranges "a"})->errors)[0],
		qr/say which data to use first/, 'it needs data');
};

subtest 'a recipe makes the lookup file, then uses it' => sub {
	$_->remove for grep { -f } $data->child('lookups')->list->each;
	my $text = <<"RECIPE";
recipe "Places"
data table hits
addresses "lookups/places.csv" from ip
    ranges '$city'
        columns -, country, region, city, latitude, longitude
    ranges '$owners'
lookup places file "lookups/places.csv" key ip column ip
canvas "Where the hits are"
    table "Hits"
        columns id, ip, city, owner
RECIPE
	$t->post_ok('/api/recipes/run' => json => { recipe => $text, dry => 1 })->status_is(200)->json_is('/ok', 1);
	ok !-e $places, 'checking it writes nothing';

	$t->post_ok('/api/recipes/run' => json => { recipe => $text })->status_is(200)->json_is('/ok', 1)
		->json_is('/steps/0/what', 'Write lookups/places.csv from the addresses in ip')
		->json_is('/steps/0/done', 1)
		->json_like('/warnings/0', qr/\Aline 3: 1 of the 3 addresses in ip are in none of the ranges files/,
			'an address in no range is a warning');
	ok -f $places, 'the file is written';
	my $id = $t->tx->res->json->{canvases}[0]{id};
	$t->get_ok("/a/$id" => { Accept => 'text/html' })->status_is(200)
		->content_like(qr{<td[^>]*>London, City of</td>}, 'the canvas shows a place')
		->content_like(qr{<td[^>]*>Docs Ltd</td>}, 'and an owner')
		->element_exists_not('.lookup-missing-note');

	$t->post_ok('/api/recipes/run' => json => { recipe => $text =~ s/\Q$owners\E/$dir\/nowhere.csv/r, dry => 1 })
		->status_is(400)->json_like('/errors/0', qr/\Aline 3: .*No file of address ranges/, 'checking finds a missing ranges file');
};

subtest 'a recipe can keep the lookup file in $TMPDIR, out of the data' => sub {
	my $tmp = Mojo::File->new(tempdir(CLEANUP => 1));
	local $ENV{TMPDIR} = $tmp->to_string;	# File::Spec reads it on each call
	my $text = <<"RECIPE";
recipe "Places"
data table hits
addresses "\$TMPDIR/places.csv" from ip
    ranges '$city'
        columns -, country, region, city, latitude, longitude
    ranges '$owners'
lookup places file "\$TMPDIR/places.csv" key ip column ip
canvas "Where the hits are, from a temporary file"
    table "Hits"
        columns id, ip, city, owner
RECIPE
	my $file = $tmp->child('places.csv');
	my $in_data = $data->child('lookups', 'places.csv');
	my $before  = -e $in_data ? join(':', (stat $in_data)[7, 9]) . $in_data->slurp : '';
	$t->post_ok('/api/recipes/run' => json => { recipe => $text, dry => 1 })->status_is(200)->json_is('/ok', 1);
	ok !-e $file, 'checking writes nothing';

	$t->post_ok('/api/recipes/run' => json => { recipe => $text })->status_is(200)->json_is('/ok', 1)
		->json_like('/steps/0/what', qr/\AWrite \Q$tmp\E.places\.csv from the addresses in ip\z/, '$TMPDIR is the temporary folder');
	ok -f $file, 'the file is written there';
	is((-e $in_data ? join(':', (stat $in_data)[7, 9]) . $in_data->slurp : ''), $before, 'and not in the data folder');
	my $id = $t->tx->res->json->{canvases}[0]{id};
	$t->get_ok("/a/$id" => { Accept => 'text/html' })->status_is(200)
		->content_like(qr{<td[^>]*>London, City of</td>}, 'the lookup reads it')
		->element_exists_not('.lookup-missing-note');

	$t->post_ok('/api/recipes/run' => json => { recipe => $text })->status_is(200)
		->json_is('/ok', 1, 'running again rewrites the file it made');

	$file->remove;
	$t->get_ok("/a/$id" => { Accept => 'text/html' })->status_is(200)
		->element_exists('.lookup-missing-note', 'a temporary file cleared away is a missing lookup, with its note');

	# Only directly in the temporary folder, only a file it made, and only
	# inside file_roots when they are set.
	my $post = sub {
		$t->post_ok('/lookups/addresses' => form => { l => 'table:hits', col => 'ip', ranges => $owners->to_string, @_ });
	};
	$tmp->child('deeper')->make_path;
	$post->(file => $tmp->child('deeper', 'x.csv')->to_string)->status_is(400)
		->json_like('/error', qr/lookups folder or in the temporary folder/, 'not a folder inside it');
	$tmp->child('theirs.csv')->spew("ip,x\n1.2.3.4,y\n");
	$post->(file => $tmp->child('theirs.csv')->to_string)->status_is(403)
		->json_like('/error', qr/was not made from addresses here/, 'and not over a file it did not make');

	my $roots = Test::Mojo->new('Database::BI', {
		data_dir => $data->to_string, model_dir => tempdir(CLEANUP => 1), file_roots => [ $data->to_string ],
	});
	$roots->post_ok('/lookups/addresses' => form => { l => 'table:hits', col => 'ip', ranges => $owners->to_string,
		file => $tmp->child('r.csv')->to_string })->status_is(400, 'file_roots without the temporary folder refuse it');
	$roots->post_ok('/lookups/save' => form => { l => 'table:hits', name => 'tmpl', file => $tmp->child('theirs.csv')->to_string, key => 'ip' })
		->json_like('/error', qr/not under data_dir or the temporary folder/, 'and so does a lookup');
};

done_testing;
