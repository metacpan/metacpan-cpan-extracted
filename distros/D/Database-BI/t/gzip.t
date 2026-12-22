#!/usr/bin/env perl

# A gzipped data file is read as the file it holds: shop.csv.gz is the table
# shop, and a rotated log such as vwf.log.1.gz is read by what is inside it.
# DataSource unzips into a folder of its own and opens that, so every format a
# plain file may have works zipped, and so do the pages, exports, merges and
# recipes that reach it.  Database::Abstraction itself reads only <table>.csv.gz
# and <table>.db.gz, and Database::Join never sees a file.
#
# Unzipping is done in Perl (IO::Uncompress::Gunzip), so it needs no program on
# the path; Test::Which finds out whether the system's gunzip is there, to check
# the files a real gzip makes (logrotate's) against it.
#
#   prove -l t/gzip.t

use strict;
use warnings;

use Test::Most;
use Test::Mojo;
use Test::Which qw(which_ok);
use File::Spec;
use File::Temp qw(tempdir);
use IO::Compress::Gzip qw(gzip $GzipError);
use Mojo::File;
use Mojo::Util qw(url_escape);

require Database::BI::Model::DataSource;
my $DS = 'Database::BI::Model::DataSource';

sub gz_file {
	my ($dir, $name, $text) = @_;
	my $path = File::Spec->catfile($dir, $name);
	gzip(\$text => $path) or die "gzip: $GzipError";
	return $path;
}

sub rows_of {
	my ($src) = @_;
	my $rows = $src->fetch_all;
	return [ map { my $r = $_; join ',', map { $r->{$_} // '' } @{ $src->columns } } @{$rows} ];
}

# ------------------------------------------------------- DataSource
subtest 'each format, zipped' => sub {
	my %files = (
		csv   => "id,item\n1,tea\n2,jam\n",
		tsv   => "id\titem\n1\ttea\n2\tjam\n",
		psv   => "id|item\n1|tea\n2|jam\n",
		json  => '[{"id":1,"item":"tea"},{"id":2,"item":"jam"}]',
		jsonl => qq({"id":1,"item":"tea"}\n{"id":2,"item":"jam"}\n),
		xml   => '<rows><row><sku>1</sku><label>tea</label></row><row><sku>2</sku><label>jam</label></row></rows>',
	);
	for my $ext (sort keys %files) {
		my $dir   = tempdir(CLEANUP => 1);
		my $table = "shop_$ext";
		my $name  = "$table.$ext.gz";
		gz_file($dir, $name, $files{$ext});
		my $src = $DS->new(directory => $dir, table => $table);
		is_deeply([ sort @{ rows_of($src) } ], $ext eq 'xml' ? ['jam,2', 'tea,1'] : ['1,tea', '2,jam'], $name);
		is_deeply([ sort @{ $src->columns } ], $name =~ /xml/ ? [qw(label sku)] : [qw(id item)], "$name: columns");
	}
};

subtest 'a name that tells nothing: what is inside decides' => sub {
	my $dir = tempdir(CLEANUP => 1);
	gz_file($dir, 'vwf.log.1.gz', qq("domain","time","n"\n"a.com","2026-12-20 03:20:42",5\n"b.com","2026-12-20 03:21:00",7\n));
	my $src = $DS->new(directory => $dir, table => 'vwf.log.1');
	is_deeply($src->columns, [qw(domain time n)], 'a quoted CSV log has its columns');
	is_deeply(rows_of($src), ['a.com,2026-12-20 03:20:42,5', 'b.com,2026-12-20 03:21:00,7'], 'and its rows');

	$dir = tempdir(CLEANUP => 1);
	gz_file($dir, 'dump.gz', "k\tv\nx\t1\n");
	is_deeply(rows_of($DS->new(directory => $dir, table => 'dump')), ['x,1'], 'tabs make it TSV');

	$dir = tempdir(CLEANUP => 1);
	gz_file($dir, 'dump.gz', '[{"a":1}]');
	is_deeply(rows_of($DS->new(directory => $dir, table => 'dump')), ['1'], 'a bracket makes it JSON');
};

subtest 'a zipped file beside a plain one is the one read' => sub {
	my $dir = tempdir(CLEANUP => 1);
	Mojo::File->new($dir, 'shop_plain.csv')->spew("id,item\n1,plain\n");
	gz_file($dir, 'shop_plain.csv.gz', "id,item\n1,zipped\n");
	is_deeply(rows_of($DS->new(directory => $dir, table => 'shop_plain')), ['1,zipped'], 'shop_plain.csv.gz is read, as Database::Abstraction does');
};

subtest 'the zipped file is the one whose time and size count' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my $gz = gz_file($dir, 'shop_mtime.csv.gz', "id,item\n1,tea\n");
	utime(1_700_000_000, 1_700_000_000, $gz) or die $!;
	my $src = $DS->new(directory => $dir, table => 'shop_mtime');
	$src->fetch_all;
	is($src->updated, 1_700_000_000, 'updated is the .gz file\'s mtime, not the copy\'s');
};

subtest 'several members (a log that was appended to after rotation)' => sub {
	my $dir = tempdir(CLEANUP => 1);
	my ($a, $b) = ("id,item\n1,tea\n", "2,jam\n");
	my ($za, $zb);
	gzip(\$a => \$za) or die; gzip(\$b => \$zb) or die;
	Mojo::File->new($dir, 'shop_members.csv.gz')->spew($za . $zb);
	is_deeply(rows_of($DS->new(directory => $dir, table => 'shop_members')), ['1,tea', '2,jam'], 'both members are read');
};

subtest 'a file that is not gzip, or is cut short, or is far too big' => sub {
	my $dir = tempdir(CLEANUP => 1);
	Mojo::File->new($dir, 'junk.csv.gz')->spew("this is not gzip at all\n");
	throws_ok { $DS->new(directory => $dir, table => 'junk') } qr/is not a readable gzip file/, 'not gzip';

	my $text = "id,item\n" . join('', map { "$_,item number $_\n" } 1 .. 5000);
	my $full = '';
	gzip(\$text => \$full) or die;
	$dir = tempdir(CLEANUP => 1);
	Mojo::File->new($dir, 'cut.csv.gz')->spew(substr($full, 0, int(length($full) / 2)));
	throws_ok { $DS->new(directory => $dir, table => 'cut') } qr/is not a readable gzip file/, 'cut short';

	$dir = tempdir(CLEANUP => 1);
	my $big = "id,item\n" . join('', map { "$_,item number $_ and some more text to fill it out\n" } 1 .. 40_000);
	gz_file($dir, 'big.csv.gz', $big);
	{
		no warnings 'once';
		local $Database::BI::Model::DataSource::GZ_MAX_MIB = 1;
		throws_ok { $DS->new(directory => $dir, table => 'big') } qr/more than 1 MiB once unzipped/, 'more than the limit';
	}
	lives_ok { $DS->new(directory => $dir, table => 'big') } 'and within the real limit it opens';
};

subtest 'the copy goes when the table does' => sub {
	my $dir = tempdir(CLEANUP => 1);
	gz_file($dir, 'shop_tmp.csv.gz', "id,item\n1,tea\n");
	my $tmp;
	{
		my $src = $DS->new(directory => $dir, table => 'shop_tmp');
		$tmp = "$src->{_gz_tmpdir}";
		ok(-d $tmp, 'there is a copy while the table is open');
	}
	ok(!-d $tmp, 'and none after');
};

# --------------------------------------------- the system's gunzip
subtest 'files a real gzip made, against the system gunzip' => sub {
	which_ok('gzip', 'gunzip') or return;

	my $dir = tempdir(CLEANUP => 1);
	my $csv = Mojo::File->new($dir, 'log.csv');
	$csv->spew("id,item\n" . join('', map { "$_,thing $_\n" } 1 .. 300));
	system('gzip', '-k', '-f', "$csv") == 0 or die "gzip failed: $?";
	ok(-f "$csv.gz", 'gzip made log.csv.gz');
	unlink "$csv";

	my $system = `gunzip -c "$csv.gz"`;
	my $src = $DS->new(directory => $dir, table => 'log');
	my @ours = map { "$_\n" } ('id,item', @{ rows_of($src) });
	is(join('', @ours), $system, 'the rows are what gunzip prints');

	# logrotate's compression of a file that was cut and appended: members joined
	my $two = Mojo::File->new($dir, 'two.csv');
	$two->spew("id,item\n1,tea\n");
	system('gzip', '-c', "$two") == 0 or die;
	my $first = `gzip -c "$two"`;
	$two->spew("2,jam\n");
	my $second = `gzip -c "$two"`;
	unlink "$two";
	Mojo::File->new($dir, 'two.csv.gz')->spew($first . $second);
	is(`gunzip -c "$dir/two.csv.gz"`, "id,item\n1,tea\n2,jam\n", 'gunzip reads the joined members');
	is_deeply(rows_of($DS->new(directory => $dir, table => 'two')), ['1,tea', '2,jam'], 'and so do we');
};

# ------------------------------------------------------- the pages
my $data_dir = tempdir(CLEANUP => 1);
gz_file($data_dir, 'shop.csv.gz', "id,item\n1,tea\n2,jam\n");
gz_file($data_dir, 'vwf.log.1.gz', qq("domain","time","n"\n"a.com","2026-12-20 03:20:42",5\n));
gz_file($data_dir, 'plan.tsv.gz', "k\tv\nx\t1\n");
gz_file($data_dir, 'rows.json.gz', '[{"a":1,"b":"x"},{"a":2,"b":"y"}]');
gz_file($data_dir, 'backup.tar.gz', "not a table\n");
my $other = tempdir(CLEANUP => 1);
gz_file($other, 'nums.csv.gz', "n,sq\n2,4\n3,9\n");
my $t = Test::Mojo->new('Database::BI', {
	data_dir  => $data_dir,
	model_dir => tempdir(CLEANUP => 1),
});

sub body_of {
	my ($url, $status) = @_;
	$t->get_ok($url)->status_is($status // 200);
	(my $body = $t->tx->res->body) =~ s/\r\n/\n/g;
	return $body;
}

subtest 'the home page and Browse list a zipped file as its table' => sub {
	my $home = body_of('/');
	like($home, qr/shop/, 'a card for shop');
	like($home, qr{href="/view/shop"}, 'which opens /view/shop');
	like(body_of('/browse?path=' . url_escape($data_dir)), qr/vwf\.log\.1\.gz/, 'Browse lists vwf.log.1.gz');
	unlike(body_of('/browse?path=' . url_escape($data_dir)), qr/backup\.tar\.gz/, 'but not a tarball');
};

subtest 'table:name, /view and /open' => sub {
	is(body_of('/export?format=csv&l=table:shop'), "id,item\n1,tea\n2,jam\n", 'table:shop');
	like(body_of('/view/shop'), qr/<td[^>]*>jam<\/td>/, '/view/shop shows the rows');
	like(body_of('/open?path=' . url_escape("$data_dir/shop.csv.gz")), qr/<td[^>]*>tea<\/td>/, '/open?path=shop.csv.gz');
	like(body_of('/open?path=' . url_escape("$data_dir/vwf.log.1.gz")), qr/<td[^>]*>a\.com<\/td>/, '/open?path=vwf.log.1.gz');
	$t->get_ok('/open?path=' . url_escape("$data_dir/backup.tar.gz"))->status_is(404, 'a tarball is not a table');
};

subtest 'exports, columns, charts and merges' => sub {
	for my $f (qw(shop.csv.gz plan.tsv.gz rows.json.gz)) {
		my $csv = body_of('/export?format=csv&l=' . url_escape("path:$data_dir/$f"));
		like($csv, qr/\A[a-z]+,[a-z]+\n/, "$f exports with its own header");
	}
	is(body_of('/export?format=csv&l=' . url_escape("path:$data_dir/rows.json.gz")), "a,b\n1,x\n2,y\n", 'a zipped JSON list');
	is(body_of('/api/columns?spec=' . url_escape("path:$data_dir/vwf.log.1.gz")), '{"columns":["domain","time","n"]}', '/api/columns');
	like(body_of('/bar?l=' . url_escape("path:$data_dir/shop.csv.gz") . '&cat=item&val=id'), qr/tea/, 'a chart');

	my $merged = body_of('/export?format=csv&l=' . url_escape("path:$data_dir/shop.csv.gz")
		. '&j=' . url_escape("path:$other/nums.csv.gz|id|n"));
	like($merged, qr/^1,tea,/m, 'two zipped files merged');
};

SKIP: {
	skip('host:path is not read on Windows', 1) if $^O eq 'MSWin32' || $^O eq 'cygwin';
	subtest 'a zipped file through host:path' => sub {
		is(body_of('/export?format=csv&l=' . url_escape("path:localhost:$data_dir/shop.csv.gz")),
			"id,item\n1,tea\n2,jam\n", 'localhost:/dir/shop.csv.gz');
	};
}

subtest 'file_roots still apply' => sub {
	my $outside = tempdir(CLEANUP => 1);
	gz_file($outside, 'secret.csv.gz', "a\n1\n");
	my $rooted = Test::Mojo->new('Database::BI', {
		data_dir => $data_dir, model_dir => tempdir(CLEANUP => 1), file_roots => [$data_dir],
	});
	$rooted->get_ok('/export?format=csv&l=' . url_escape("path:$data_dir/shop.csv.gz"))->status_is(200, 'inside');
	$rooted->get_ok('/export?format=csv&l=' . url_escape("path:$outside/secret.csv.gz"))->status_is(404, 'outside');
};

subtest 'a recipe reads a zipped file, and a pattern matches them' => sub {
	my $r = do {
		$t->post_ok('/api/recipes/run' => json => { recipe => qq{recipe "Z"\ndata file "$data_dir/shop.csv.gz"\nfield f = 1\ncanvas "C"\n  table\n} });
		$t->tx->res->json;
	};
	is($r->{ok}, 1, 'data file "x.csv.gz"') or diag explain $r;

	my $logs = tempdir(CLEANUP => 1);
	gz_file($logs, 'a.csv.gz', "day,n\n1,5\n");
	gz_file($logs, 'b.csv.gz', "day,n\n2,7\n");
	$t->post_ok('/api/recipes/run' => json => { recipe => qq{recipe "Y"\ndata files "$logs/*.csv.gz"\nfield f = 1\ncanvas "C"\n  table\n} });
	$r = $t->tx->res->json;
	is($r->{ok}, 1, 'data files "*.csv.gz"') or diag explain $r;
};

done_testing();
