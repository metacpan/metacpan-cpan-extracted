#!/usr/bin/env perl

# ======================================================================
# connection_cache.t - one DBI connection per database, shared by every
# table object that opens it (0.58).
#
# A caller normally makes one object per table, all pointing at the same
# database.  Each of those used to dial its own connection and reapply the
# SQLite PRAGMAs; they now share the handle, reference counted so that the
# connection is still closed when the last object using it goes away.
#
# No Test::NoWarnings: plan skip_all in BEGIN would exit early and its END
# block would report a test against a closed plan (see CLAUDE.md).
# ======================================================================

use strict;
use warnings;

use Test::Most;
use File::Temp qw(tempdir);
use File::Spec;
use Scalar::Util qw(refaddr);

BEGIN {
	eval { require DBD::SQLite; 1 }
		or plan skip_all => 'DBD::SQLite required';
}

# Two classes, so that one database file holds two tables and the objects
# that read them are the normal one-class-per-table kind.
{ package Database::cachea; use parent 'Database::Abstraction'; }
{ package Database::cacheb; use parent 'Database::Abstraction'; }

sub _make_file {
	my $file = shift;

	my $dbh = DBI->connect("dbi:SQLite:dbname=$file", undef, undef,
		{ RaiseError => 1, AutoCommit => 1 });
	$dbh->do('CREATE TABLE cachea (entry TEXT PRIMARY KEY, v TEXT)');
	$dbh->do('CREATE TABLE cacheb (entry TEXT PRIMARY KEY, v TEXT)');
	$dbh->do(q{INSERT INTO cachea VALUES ('a1', 'one'), ('a2', 'two')});
	$dbh->do(q{INSERT INTO cacheb VALUES ('b1', 'one'), ('b2', 'two'), ('b3', 'three')});
	$dbh->disconnect();

	return $file;
}

sub _cache_size {
	return scalar keys %Database::Abstraction::_connection_cache;
}

my $dir  = tempdir(CLEANUP => 1);
my $file = _make_file(File::Spec->catfile($dir, 'shared.sql'));
my $dsn  = "dbi:SQLite:dbname=$file";

my ($a, $b);

subtest 'objects on one DSN share a connection' => sub {
	$a = Database::cachea->new(dsn => $dsn, no_entry => 1);
	$b = Database::cacheb->new(dsn => $dsn, no_entry => 1);

	is $a->count(), 2, 'first table reads its rows';
	is $b->count(), 3, 'second table reads its rows';

	is refaddr($a->dbi_source()->{'dbh'}), refaddr($b->dbi_source()->{'dbh'}),
		'both objects use the same DBI handle';
	is _cache_size(), 1, 'one entry in the connection cache';
};

subtest 'shared handle serves every query method' => sub {
	my $rows = $a->selectall_arrayref(sort_by => 'entry');
	is scalar(@{$rows}), 2, 'selectall_arrayref on the first table';
	is $rows->[0]{'v'}, 'one', 'first row comes from the right table';

	my $row = $b->fetchrow_hashref(entry => 'b3');
	is $row->{'v'}, 'three', 'fetchrow_hashref on the second table';

	is scalar @{$a->columns()}, 2, 'columns() of the first table';
	is $b->count(entry => 'b1'), 1, 'count with criteria on the second table';
};

subtest 'the connection outlives one of its users' => sub {
	my $dbh = $b->dbi_source()->{'dbh'};
	undef $a;

	ok _cache_size() == 1, 'cache still holds the connection';
	is $b->count(), 3, 'the remaining object still queries';
	is refaddr($b->dbi_source()->{'dbh'}), refaddr($dbh), 'and uses the same handle';
};

subtest 'the last user closes the connection' => sub {
	my $dbh = $b->dbi_source()->{'dbh'};
	undef $b;

	is _cache_size(), 0, 'cache entry removed when the last object is destroyed';
	ok !$dbh->{'Active'}, 'handle is no longer active';
};

subtest 'a different DSN gets its own connection' => sub {
	my $other = _make_file(File::Spec->catfile($dir, 'other.sql'));

	my $c = Database::cachea->new(dsn => "dbi:SQLite:dbname=$other", no_entry => 1);
	my $d = Database::cachea->new(dsn => $dsn, no_entry => 1);

	$c->count();
	$d->count();

	isnt refaddr($c->dbi_source()->{'dbh'}), refaddr($d->dbi_source()->{'dbh'}),
		'two databases do not share a handle';
	is _cache_size(), 2, 'one cache entry per database';
};

subtest 'credentials are part of the key' => sub {
	my $user = Database::cachea->new(dsn => $dsn, no_entry => 1, username => 'one');
	my $pass = Database::cachea->new(dsn => $dsn, no_entry => 1, username => 'two');

	$user->count();
	$pass->count();

	isnt refaddr($user->dbi_source()->{'dbh'}), refaddr($pass->dbi_source()->{'dbh'}),
		'a different username does not reuse the handle';
};

subtest 'a clone takes its own reference to the shared connection' => sub {
	my $src = Database::cachea->new(dsn => $dsn, no_entry => 1);
	$src->count();

	my $clone = $src->new();
	$clone->count();
	is refaddr($clone->dbi_source()->{'dbh'}), refaddr($src->dbi_source()->{'dbh'}),
		'clone uses the shared connection';

	undef $clone;
	is $src->count(), 2, 'source object still queries after the clone is destroyed';
};

subtest 'file-backed SQLite tables share a connection' => sub {
	# Both objects pick shared.sql by name and read a different table in it.
	my $t1 = Database::cachea->new(directory => $dir, dbname => 'shared', no_entry => 1);
	my $t2 = Database::cacheb->new(directory => $dir, dbname => 'shared', no_entry => 1);

	is $t1->count(), 2, 'file-backed first table';
	is $t2->count(), 3, 'file-backed second table';
	is refaddr($t1->dbi_source()->{'dbh'}), refaddr($t2->dbi_source()->{'dbh'}),
		'both file-backed objects use the same DBI handle';
};

subtest 'each_row survives another object preparing the same SQL' => sub {
	# Both objects stream the same table, so their SQL is identical and the
	# shared handle's statement cache is the same cache.  If each_row used
	# prepare_cached, the query in the callback would be handed each_row's
	# still-active handle, finish it, and end the iteration after one row.
	my $walker = Database::cachea->new(dsn => $dsn);
	my $other  = Database::cachea->new(dsn => $dsn);

	my @seen;
	my $n = $walker->each_row(sub {
		my $row = shift;
		push @seen, $row->{'entry'};
		$other->selectall_arrayref();
		return 1;
	});

	is $n, 2, 'each_row visited every row';
	is_deeply \@seen, ['a1', 'a2'], 'the iteration was not truncated';

	# The reverse direction: a cached statement must not disturb each_row.
	my @again;
	$other->selectall_arrayref();
	my $m = $walker->each_row(sub { push @again, $_[0]{'entry'}; 1 });
	is $m, 2, 'each_row still visits every row after the cache is warm';
};

done_testing();
