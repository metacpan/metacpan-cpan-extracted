#!/usr/bin/env perl

# Database::Join 0.012.0 documents two things Database::Abstraction 0.59 reads:
# AmberDB tables, and "host:path" as a directory.  These check that Database::BI
# opens both, from the library (DataSource) and from the pages.
#
#   - an AmberDB table has no header, so its fields are field1, field2 ...
#     (before, the page showed the columns "entry" and "value", all empty)
#   - host:path and user@host:path name a file on another computer, or here
#     when the host is this computer (localhost, a loopback address or its own
#     name); here, the same checks apply as to a plain path (file_roots)
#
# Not run on Windows for host:path, where a drive letter looks the same.
# Skipped without AmberDB, DB_File or Database::Abstraction 0.59.
#
#   prove -l t/amberdb.t

use strict;
use warnings;

use Test::Most;
use Test::Mojo;
use File::Spec;
use File::Temp qw(tempdir);
use Mojo::Util qw(url_escape);

BEGIN {
	my $ok = eval { require Database::Abstraction; Database::Abstraction->VERSION(0.59); require AmberDB; require DB_File; 1 };
	plan skip_all => 'needs Database::Abstraction 0.59, AmberDB and DB_File' unless $ok;
}

require Database::BI::Model::DataSource;
my $DS = 'Database::BI::Model::DataSource';
my $windows = ($^O eq 'MSWin32' || $^O eq 'cygwin');

my $dir = tempdir(CLEANUP => 1);
{
	my $adb = AmberDB->new(
		path => { dbase_dir => $dir },
		cfg  => { use_simple => 1, no_backup => 1, user => 'test' },
	);
	$adb->insert_id('people', 'alice', 'Alice', 'London', 42);
	$adb->insert_id('people', 'bob',   'Bob',   'Paris',  17);
	$adb->insert_id('people', 'carol', 'Carol', 'Paris',  19);
	$adb->insert_id('extra',  'alice', 'gold');
	$adb->insert_id('extra',  'bob',   'silver');
}
my $people = File::Spec->catfile($dir, 'people.db');
my $extra  = File::Spec->catfile($dir, 'extra.db');

my $t = Test::Mojo->new('Database::BI');
$t->app->config->{model_dir} = tempdir(CLEANUP => 1);
$t->app->config->{data_dir}  = tempdir(CLEANUP => 1);

sub body_of {
	my ($url) = @_;
	$t->get_ok($url)->status_is(200);
	(my $body = $t->tx->res->body) =~ s{\r\n}{\n}g;
	return $body;
}

# ----------------------------------------------------------------- AmberDB
subtest 'an AmberDB table opened through DataSource' => sub {
	my $src = $DS->new(directory => $dir, table => 'people');
	is_deeply($src->columns, [qw(entry field1 field2 field3)], 'its columns are entry, field1, field2, field3');
	my $rows = $src->fetch_all;
	is(scalar(@{$rows}), 3, 'three rows');
	my ($alice) = grep { $_->{entry} eq 'alice' } @{$rows};
	is_deeply([ @{$alice}{qw(field1 field2 field3)} ], [qw(Alice London 42)], 'a row holds every field');

	my $short = $DS->new(directory => $dir, table => 'extra');
	is_deeply($short->columns, [qw(entry field1)], 'a table with fewer fields has fewer columns');
};

subtest 'an AmberDB table on its pages' => sub {
	my $html = body_of('/open?path=' . url_escape($people));
	like($html, qr/<th[^>]*>field2<\/th>/, '/open shows the field columns');
	like($html, qr/<td[^>]*>London<\/td>/, '/open shows the values');
	unlike($html, qr/<th[^>]*>value<\/th>/, 'there is no column named value');

	my $csv = body_of('/export?format=csv&l=' . url_escape("path:$people"));
	is($csv, "entry,field1,field2,field3\nalice,Alice,London,42\nbob,Bob,Paris,17\ncarol,Carol,Paris,19\n", 'export holds every field');

	my $cols = body_of('/api/columns?spec=' . url_escape("path:$people"));
	is($cols, '{"columns":["entry","field1","field2","field3"]}', '/api/columns lists the fields');

	my $chart = body_of('/bar?l=' . url_escape("path:$people") . '&cat=field2&val=field3');
	like($chart, qr/Paris/, 'a chart can use a field');
};

subtest 'two AmberDB tables merged (Database::Join)' => sub {
	my $j = url_escape("path:$extra|entry|entry");
	for my $backend (qw(1 0)) {
		local $ENV{BI_FORCE_PERL_AGG} = $backend;
		my $csv = body_of('/export?format=csv&l=' . url_escape("path:$people") . "&j=$j");
		my %by = map { (split /,/, $_)[0] => $_ } grep { length } split /\n/, $csv;
		like($by{alice}, qr/,gold,Alice,London,42\z/, 'a matched row has both sides');
		like($by{carol}, qr/\Acarol,,Carol,Paris,19\z/, 'a row with no partner keeps the left side');
	}
};

# --------------------------------------------------------------- host:path
SKIP: {
	skip('host:path is not read on Windows, where a drive letter looks the same', 4) if $windows;

	subtest 'split_remote and host_path' => sub {
		is_deeply([ $DS->can('split_remote')->('web1:/srv/a.csv') ], [ 'web1', '/srv/a.csv' ], 'host:path');
		is_deeply([ $DS->can('split_remote')->('me@web1.example.com:/srv') ], [ 'me@web1.example.com', '/srv' ], 'user@host:path');
		is_deeply([ $DS->can('split_remote')->($dir) ], [], 'a folder that exists is not split');
		is_deeply([ $DS->can('split_remote')->('http://example.com/x') ], [], 'a URL is not split');
		is_deeply([ $DS->can('split_remote')->('web1:relative/x') ], [], 'a path that is not absolute is not split');
		is_deeply([ $DS->can('split_remote')->(undef) ], [], 'undef');
		my $hp = $DS->can('host_path');
		is($hp->('web1:/srv/a.csv'), '/../web1/srv/a.csv', 'another computer becomes /../host/path');
		is($hp->('me@web1:/srv/a.csv'), '/../me@web1/srv/a.csv', 'with a user');
		is($hp->('localhost:/srv/a.csv'), '/srv/a.csv', 'localhost is here');
		is($hp->('127.0.0.1:/srv/a.csv'), '/srv/a.csv', 'a loopback address is here');
		is($hp->($people), $people, 'a plain path is unchanged');
		is($hp->("localhost:$dir"), $dir, 'a folder is its path');
		my ($split) = $DS->can('split_path')->("localhost:$people#sales");
		is($split, $people, 'split_path rewrites the file and still splits the table');
	};

	subtest 'directory => host:path (DataSource)' => sub {
		for my $d ("localhost:$dir", "127.0.0.1:$dir") {
			my $src = $DS->new(directory => $d, table => 'people');
			is(scalar(@{ $src->fetch_all }), 3, "rows through '$d'");
		}
		if (defined(my $user = getpwuid($<))) {
			my $src = $DS->new(directory => "$user\@localhost:$dir", table => 'people');
			is(scalar(@{ $src->fetch_all }), 3, 'rows through user@localhost');
		}
		throws_ok { $DS->new(directory => "$dir/missing", table => 'people') } qr/does not exist/,
			'a missing folder still croaks';
	};

	subtest 'host:path on the pages' => sub {
		for my $h ('localhost', '127.0.0.1') {
			my $spec = "path:$h:$people";
			my $html = body_of('/open?path=' . url_escape("$h:$people"));
			like($html, qr/<td[^>]*>London<\/td>/, "/open?path=$h:... shows the table");

			my $csv = body_of('/export?format=csv&l=' . url_escape($spec));
			like($csv, qr/\Aentry,field1,field2,field3\nalice,Alice,London,42\n/, "l=$spec exports it");

			my $merged = body_of('/export?format=csv&l=' . url_escape($spec) . '&j=' . url_escape("path:$h:$extra|entry|entry"));
			like($merged, qr/^alice,gold,Alice,London,42$/m, "merged with another host:path table ($h)");
		}
		my $cols = body_of('/api/columns?spec=' . url_escape("path:localhost:$people"));
		like($cols, qr/field3/, '/api/columns reads it');

		# A CSV through the shorthand, so it is not only AmberDB
		my $csvdir = tempdir(CLEANUP => 1);
		open(my $fh, '>', File::Spec->catfile($csvdir, 'shop.csv')) or die $!;
		print $fh "id,item\n1,tea\n2,jam\n";
		close $fh or die $!;
		like(body_of('/export?format=csv&l=' . url_escape("path:localhost:$csvdir/shop.csv")), qr/^1,tea$/m, 'a CSV file too');
	};

	subtest 'host:path obeys file_roots' => sub {
		local $t->app->config->{file_roots} = [$dir];
		$t->get_ok('/export?format=csv&l=' . url_escape("path:localhost:$people"))->status_is(200, 'inside the roots');
		$t->get_ok('/export?format=csv&l=' . url_escape('path:localhost:/etc/hostname'))->status_is(404, 'outside the roots');
		$t->get_ok('/open?path=' . url_escape('localhost:/etc/hostname'))->status_isnt(200, '/open outside the roots');
		$t->get_ok('/export?format=csv&l=' . url_escape("path:other.invalid:$people"))->status_is(404,
			'another computer is refused while roots are set');
	};

}

done_testing();
