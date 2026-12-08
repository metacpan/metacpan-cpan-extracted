#!/usr/bin/env perl

# ======================================================================
# fetchall_arrayref.t - collecting SQL result rows with
# $sth->fetchall_arrayref({}) instead of a fetchrow_hashref loop (0.58).
#
# The change is meant to be invisible to callers, so each test compares
# the method with a hand-written fetchrow_hashref loop over the same SQL -
# the code the module used before.  Rows are rendered to a string before
# comparison so one assertion covers row order, column names (including
# case), NULLs and values.
#
# No Test::NoWarnings: plan skip_all in BEGIN would exit early and its END
# block would report a test against a closed plan (see CLAUDE.md).
# ======================================================================

use strict;
use warnings;

use Test::Most;
use File::Temp qw(tempdir);
use File::Spec;

BEGIN {
	eval { require DBD::SQLite; 1 }
		or plan skip_all => 'DBD::SQLite required for the SQL path';
}

{ package Database::fetchall; use parent 'Database::Abstraction'; }

my $dir = tempdir(CLEANUP => 1);
my $file;
my $baseline_dbh;

sub _make_sqlite {
	my ($dir, $stem) = @_;

	my $file = File::Spec->catfile($dir, "$stem.sql");
	my $dbh = DBI->connect("dbi:SQLite:dbname=$file", undef, undef,
		{ RaiseError => 1, AutoCommit => 1 });
	$dbh->do(q{CREATE TABLE fetchall (entry TEXT PRIMARY KEY, name TEXT, score INTEGER, note TEXT)});
	my $insert = $dbh->prepare(q{INSERT INTO fetchall (entry, name, score, note) VALUES (?, ?, ?, ?)});
	for my $i (1 .. 6) {
		$insert->execute(sprintf('e%02d', $i), "name$i", $i * 10, $i == 3 ? undef : "note$i");
	}
	$dbh->disconnect();

	return $file;
}

# The rows a fetchrow_hashref loop returns for the same SQL.
sub _by_hand {
	my ($sql, @args) = @_;

	$baseline_dbh ||= DBI->connect("dbi:SQLite:dbname=$file", undef, undef, { RaiseError => 1 });
	my $sth = $baseline_dbh->prepare($sql);
	$sth->execute(@args);

	my @rows;
	while(my $href = $sth->fetchrow_hashref()) {
		push @rows, $href;
	}
	$sth->finish();

	return \@rows;
}

sub _render_row {
	my $row = shift;

	return join ',', map {
		$_ . '=' . (defined($row->{$_}) ? $row->{$_} : 'NULL')
	} sort keys %{$row};
}

sub _render {
	my $rows = shift;

	return 'undef' unless defined $rows;

	return join ' | ', map { _render_row($_) } @{$rows};
}

$file = _make_sqlite($dir, 'fetchall');
my $db = Database::fetchall->new(directory => $dir);

subtest 'all rows' => sub {
	is _render($db->selectall_arrayref()), _render(_by_hand('SELECT * FROM fetchall ORDER BY entry')),
		'same rows, values and order as a fetchrow_hashref loop';
};

subtest 'column names' => sub {
	my $rows = $db->selectall_arrayref(entry => 'e01');
	is_deeply [sort keys %{$rows->[0]}], [qw(entry name note score)],
		'keys are the table column names, case preserved';
};

subtest 'criteria' => sub {
	is _render($db->selectall_arrayref(name => 'name2')),
		_render(_by_hand('SELECT * FROM fetchall WHERE name = ? ORDER BY entry', 'name2')),
		'equality criteria';
	is _render($db->selectall_arrayref(name => 'name%')),
		_render(_by_hand('SELECT * FROM fetchall WHERE name LIKE ? ORDER BY entry', 'name%')),
		'LIKE criteria';
};

subtest 'no matching rows' => sub {
	ok !defined $db->selectall_arrayref(name => 'nope'), 'selectall_arrayref returns undef';
	my @rows = $db->selectall_array(name => 'nope');
	is scalar(@rows), 0, 'selectall_array returns an empty list';
	ok !defined scalar $db->selectall_array(name => 'nope'), 'selectall_array scalar returns undef';
};

subtest 'NULL values' => sub {
	my $rows = $db->selectall_arrayref(entry => 'e03');
	is $rows->[0]{'note'}, undef, 'NULL column comes back undef';
	is _render($rows), _render(_by_hand(q{SELECT * FROM fetchall WHERE entry = 'e03'})),
		'NULL renders the same as by hand';
};

subtest 'sort_by, limit and offset' => sub {
	is _render($db->selectall_arrayref(sort_by => ['score', 'DESC'])),
		_render(_by_hand('SELECT * FROM fetchall ORDER BY score DESC')),
		'sort_by';
	is _render($db->selectall_arrayref(entry => 'e%', sort_by => 'entry', limit => 2, offset => 1)),
		_render(_by_hand('SELECT * FROM fetchall WHERE entry LIKE ? ORDER BY entry LIMIT 2 OFFSET 1', 'e%')),
		'limit and offset';
};

subtest 'columns projection' => sub {
	my $rows = $db->selectall_arrayref(columns => ['name', 'score']);
	is_deeply [sort keys %{$rows->[0]}], [qw(name score)], 'only the projected columns are returned';
	is _render($rows), _render(_by_hand('SELECT name, score FROM fetchall ORDER BY entry')),
		'projected rows match';
};

subtest 'selectall_array' => sub {
	my @rows = $db->selectall_array();
	is scalar(@rows), 6, 'list context returns every row';
	is _render(\@rows), _render(_by_hand('SELECT * FROM fetchall ORDER BY entry')),
		'list context rows match';

	my $first = $db->selectall_array(name => 'name%');
	is ref($first), 'HASH', 'scalar context returns one hashref, not an arrayref';
	is _render([$first]), _render([_by_hand('SELECT * FROM fetchall ORDER BY entry')->[0]]),
		'scalar context returns the first row';
};

subtest 'DBD::CSV SQL path matches the slurp path' => sub {
	eval { require DBD::CSV; 1 } or plan skip_all => 'DBD::CSV required';

	my $csv_dir = tempdir(CLEANUP => 1);
	my $csv = File::Spec->catfile($csv_dir, 'fetchallcsv.csv');
	open(my $fh, '>', $csv) or die "cannot write $csv: $!";
	print $fh "entry,name,score\n";
	print $fh "e1,alpha,10\ne2,beta,20\ne3,gamma,30\n";
	close $fh;

	{ package Database::fetchallcsv; use parent 'Database::Abstraction'; }

	my $slurped = Database::fetchallcsv->new(directory => $csv_dir, sep_char => ',');
	my $sql     = Database::fetchallcsv->new(directory => $csv_dir, sep_char => ',', max_slurp_size => 0);

	my @sql_rows   = @{$sql->selectall_arrayref()};
	my @slurp_rows = @{$slurped->selectall_arrayref()};

	is $sql->{'type'}, 'CSV', 'max_slurp_size => 0 uses DBD::CSV (DBI) rather than the slurp path';
	ok !defined $sql->{'data'}, 'nothing was slurped';
	is_deeply [sort map { _render_row($_) } @sql_rows],
		[sort map { _render_row($_) } @slurp_rows],
		'DBI rows equal slurped rows (the slurp path returns hash order)';
};

done_testing();
