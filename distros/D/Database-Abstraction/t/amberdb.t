#!/usr/bin/env perl
# AmberDB simple-mode backend: a Berkeley DB Hash file whose values start with
# "\0ABR", read through AmberDB and slurped like DBM::Deep.  Schema mode is a
# TODO (see _open).

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use Test::Most;
# 5.26.6 is the first AmberDB whose use_simple mode writes a flat <name>.db and
# accepts non-numeric ids; 5.26.5 writes table/<name>.db and fails insert_id().
use Test::Needs { AmberDB => 'v5.26.6' }, 'DB_File';

BEGIN {
	package Database::amberpeople;
	use base 'Database::Abstraction';
}

my $dir = tempdir(CLEANUP => 1);
{
	my $adb = AmberDB->new(
		path => { dbase_dir => $dir },
		cfg => { use_simple => 1, no_backup => 1, user => 'test' },
	);
	$adb->insert_id('amberpeople', 'alice', 'Alice', 'London', 42);
	$adb->insert_id('amberpeople', 'bob', 'Bob', 'Paris', 7);
	$adb->insert_id('amberpeople', 'carol', 'Carol', 'Paris', 19);
}

my $db = Database::amberpeople->new(directory => $dir, column_names => [qw(name city age)]);

is($db->count(), 3, 'count');
is($db->{'type'}, 'AmberDB', 'type is AmberDB, not BerkeleyDB');
ok(!$db->{'berkeley'}, 'not treated as a plain BerkeleyDB file');
is_deeply($db->columns(), [qw(age city entry name)], 'columns: id + named fields, sorted');

my $row = $db->fetchrow_hashref('bob');
is($row->{'name'}, 'Bob', 'fetchrow_hashref by key');
is($row->{'age'}, 7, 'numeric field');
is($row->{'entry'}, 'bob', 'key is in the id column');

my $paris = $db->selectall_arrayref(city => 'Paris');
is_deeply([sort map { $_->{'name'} } @{$paris}], [qw(Bob Carol)], 'criteria');
is($db->count(city => 'Paris'), 2, 'count with criteria');
is($db->name(entry => 'alice'), 'Alice', 'AUTOLOAD column lookup');

my $limited = $db->selectall_arrayref(sort_by => 'name', limit => 2);
is_deeply([map { $_->{'name'} } @{$limited}], [qw(Alice Bob)], 'sort_by and limit');

is_deeply([map { $_->{'name'} } @{$db->query()->where(city => 'Paris')->order_by('name')->all()}],
	[qw(Bob Carol)], 'query builder delegates in memory');

# Without column_names the fields are called field1..N
my $anon = Database::amberpeople->new(directory => $dir);
is($anon->fetchrow_hashref('alice')->{'field2'}, 'London', 'default column names');

# no_entry mode: an ordered arrayref of rows
my $ne = Database::amberpeople->new(directory => $dir, no_entry => 1, column_names => [qw(name city age)]);
is($ne->count(), 3, 'no_entry count');
is($ne->selectall_arrayref(name => 'Carol')->[0]{'age'}, 19, 'no_entry criteria');

# A plain BerkeleyDB file is not claimed by the AmberDB backend
{
	my $d2 = tempdir(CLEANUP => 1);
	require Fcntl;
	tie my %h, 'DB_File', File::Spec->catfile($d2, 'plainbdb.db'), Fcntl::O_RDWR() | Fcntl::O_CREAT(), 0644, $DB_File::DB_HASH or die $!;
	$h{'k'} = 'v';
	untie %h;
	{ package Database::plainbdb; our @ISA = ('Database::Abstraction'); }
	my $plain = Database::plainbdb->new(directory => $d2);
	$plain->count();
	is($plain->{'type'}, 'BerkeleyDB', 'plain BerkeleyDB file still a BerkeleyDB');
}

# Constructor validation
throws_ok { Database::amberpeople->new(directory => $dir, column_names => ['a', '']) } qr/non-empty strings/, 'empty column name rejected';
throws_ok { Database::amberpeople->new(directory => $dir, column_names => 'x') } qr/must be an arrayref/, 'column_names must be an arrayref';

done_testing();
