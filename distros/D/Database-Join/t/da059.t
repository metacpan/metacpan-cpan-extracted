#!perl -w

# Database::Abstraction 0.59 features used through Database::Join:
#   - the AmberDB backend (a Berkeley DB Hash file read through AmberDB)
#   - "host:path" and "user@host:path" as shorthand for host + directory
#     (only the local host is used, so no SSH is needed)

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use Test::Most;
use Test::Needs { 'Database::Abstraction' => '0.59' };

use Database::Join;

{ package Database::djamb_people; our @ISA = ('Database::Abstraction'); }
{ package Database::djamb_extra;  our @ISA = ('Database::Abstraction'); }
{ package Database::djamb_city;   our @ISA = ('Database::Abstraction'); }

sub write_csv {
	my ($dir, $name, @lines) = @_;
	open(my $fh, '>', File::Spec->catfile($dir, "$name.csv")) or die $!;
	print $fh map { "$_\n" } @lines;
	close $fh or die $!;
}

sub keys_of { return join ',', map { $_->{entry} } @{ $_[0] } }

# A plain table: entry!population (as a join partner for the AmberDB table)
my $csv_dir = tempdir(CLEANUP => 1);
write_csv($csv_dir, 'djamb_city', 'entry!population', 'London!9000', 'Paris!2000', 'Rome!2800');

# ---------------------------------------------------------------- host:path
# The shorthand is not recognised on Windows, where a drive letter or UNC path
# would be misread, and a directory name may not contain a colon there.  The
# skip is outside the subtest: plan(skip_all) inside one reports "No tests run".
SKIP: {
	skip('host:path shorthand is not supported on Windows', 1)
		if $^O eq 'MSWin32' || $^O eq 'cygwin';

	subtest 'host:path shorthand' => sub {
		my @forms = ("localhost:$csv_dir", "127.0.0.1:$csv_dir");
		if (defined(my $user = getpwuid($<))) {
			push @forms, "$user\@localhost:$csv_dir";
		}

		my $plain = Database::djamb_city->new(directory => $csv_dir);
		my $want  = $plain->selectall_arrayref(sort_by => 'entry');
		is(scalar(@{$want}), 3, 'fixture has 3 rows');

		for my $dir (@forms) {
			my $city = Database::djamb_city->new(directory => $dir);
			is_deeply($city->selectall_arrayref(sort_by => 'entry'), $want, "same rows via '$dir'");
		}

		# A joined view over a host:path table and a plain one
		my $people_dir = tempdir(CLEANUP => 1);
		write_csv($people_dir, 'djamb_people', 'entry!city', 'London!UK', 'Paris!FR', 'Oslo!NO');
		my $people = Database::djamb_people->new(directory => $people_dir);
		for my $dir (@forms) {
			my $city = Database::djamb_city->new(directory => $dir);
			for my $backend (qw(array sqlite)) {
				my $j = Database::Join->new(databases => [$people, $city], join_column => 'entry',
					backend => $backend);
				my $rows = $j->selectall_arrayref(sort_by => 'entry');
				is(keys_of($rows), 'London,Oslo,Paris', "left join via '$dir' ($backend)");
				is((grep { $_->{entry} eq 'Oslo' } @{$rows})[0]{population}, undef, 'Oslo has no population');
				is((grep { $_->{entry} eq 'Paris' } @{$rows})[0]{population}, 2000, 'Paris population merged');
			}
			my $inner = Database::Join->new(databases => [$people, $city], join_column => 'entry',
				join_type => 'inner');
			is(keys_of($inner->selectall_arrayref(sort_by => 'entry')), 'London,Paris', "inner join via '$dir'");
		}

		# A directory that exists locally is never split
		my $odd = tempdir(CLEANUP => 1);
		my $colon = File::Spec->catdir($odd, 'a:b');
		mkdir $colon or die $!;
		write_csv($colon, 'djamb_city', 'entry!population', 'Oslo!700');
		my $c = Database::djamb_city->new(directory => $colon);
		is(keys_of($c->selectall_arrayref()), 'Oslo', 'local directory containing a colon is not split');

		throws_ok { Database::djamb_city->new(directory => 'no_such_dir_x') } qr/not a directory/,
			'a plain missing directory still croaks';

	};
}

# ------------------------------------------------------------------ AmberDB
subtest 'AmberDB' => sub {
	Test::Needs::test_needs('AmberDB', 'DB_File');

	my $dir = tempdir(CLEANUP => 1);
	{
		my $adb = AmberDB->new(
			path => { dbase_dir => $dir },
			cfg  => { use_simple => 1, no_backup => 1, user => 'test' },
		);
		$adb->insert_id('djamb_people', 'alice', 'Alice', 'London', 42);
		$adb->insert_id('djamb_people', 'bob',   'Bob',   'Paris',  17);
		$adb->insert_id('djamb_people', 'carol', 'Carol', 'Paris',  19);
		$adb->insert_id('djamb_people', 'dave',  'Dave',  'Oslo',   55);
		$adb->insert_id('djamb_extra', 'alice', 'gold');
		$adb->insert_id('djamb_extra', 'bob',   'silver');
		$adb->insert_id('djamb_extra', 'erin',  'bronze');
	}

	my $people = Database::djamb_people->new(directory => $dir, column_names => [qw(name city age)]);
	my $extra  = Database::djamb_extra->new(directory => $dir, column_names => [qw(tier)]);
	# The type is set when the table is first opened, which Database::Join
	# does at construction (it asks each table for its columns)
	Database::Join->new(databases => [$people, $extra], join_column => 'entry');
	# Database::Abstraction recognises an AmberDB table by looking only at the
	# first record Berkeley DB returns, and the order depends on the Berkeley DB
	# build and architecture.  A table that is not recognised falls back to
	# BerkeleyDB (columns entry/value), which is not Database::Join's doing.
	# CPAN Testers report ddb04cea-fcb3-11f1-978d-f2396e8775ea (aarch64).
	my @unrecognised = grep { ($_->{type} // '') ne 'AmberDB' } $people, $extra;
	if(@unrecognised) {
		diag('Database::Abstraction did not recognise the table as AmberDB (type: '
			. join(', ', map { $_->{type} // 'undef' } @unrecognised) . '); skipping');
		pass('AmberDB detection is platform dependent; skipped');
		return;
	}
	is($people->{type}, 'AmberDB', 'people table is recognised as AmberDB');
	is($extra->{type},  'AmberDB', 'extra table is recognised as AmberDB');

	for my $backend (qw(array sqlite auto)) {
		my %o = (backend => $backend);

		# AmberDB joined with AmberDB
		my $j = Database::Join->new(databases => [$people, $extra], join_column => 'entry', %o);
		is_deeply($j->columns, [qw(age city entry name tier)], "$backend: merged columns");

		my $left = $j->selectall_arrayref(sort_by => 'entry');
		is(keys_of($left), 'alice,bob,carol,dave', "$backend: left join keeps primary keys");
		is((grep { $_->{entry} eq 'alice' } @{$left})[0]{tier}, 'gold', "$backend: secondary column merged");
		is((grep { $_->{entry} eq 'dave' } @{$left})[0]{tier}, undef, "$backend: unmatched row has no tier");
		is($j->count, 4, "$backend: count");
		is($j->fetchrow_hashref('bob')->{name}, 'Bob', "$backend: fetchrow_hashref");

		# Criteria routed to each side
		is(keys_of($j->selectall_arrayref(city => 'Paris', sort_by => 'entry')), 'bob,carol', "$backend: criterion on primary");
		is(keys_of($j->selectall_arrayref(tier => 'silver')), 'bob', "$backend: criterion on secondary acts as inner");
		# The ages are all two digits: values from an untyped source are compared as
		# text, as they are for a CSV table.
		# A slurped table has no DBI handle, so only the SQLite backend can apply
		# operator criteria (as for the TSV and XLSX tables)
		if ($backend eq 'sqlite') {
			is(keys_of($j->selectall_arrayref(age => { '>' => 40 }, sort_by => 'entry')), 'alice,dave', "$backend: operator criterion");
			is(keys_of($j->selectall_arrayref(city => { IN => ['Paris', 'Oslo'] }, sort_by => 'entry')), 'bob,carol,dave',
				"$backend: IN criterion");
			is(keys_of($j->selectall_arrayref(city => { '-in' => ['Paris', 'Oslo'] }, sort_by => 'entry')), 'bob,carol,dave',
				"$backend: -in criterion");
		}
		is(keys_of($j->selectall_arrayref(sort_by => ['age', 'DESC'], limit => 2)), 'dave,alice', "$backend: sort_by, limit");

		my $inner = Database::Join->new(databases => [$people, $extra], join_column => 'entry',
			join_type => 'inner', %o);
		is(keys_of($inner->selectall_arrayref(sort_by => 'entry')), 'alice,bob', "$backend: inner join");

		my $outer = Database::Join->new(databases => [$people, $extra], join_column => 'entry',
			join_type => 'outer', %o);
		is(keys_of($outer->selectall_arrayref(sort_by => 'entry')), 'alice,bob,carol,dave,erin', "$backend: outer join");

		# AmberDB joined with a delimited-file table
		my $city = Database::djamb_city->new(directory => $csv_dir);
		my $mixed = Database::Join->new(databases => [$people, $city], join_column => 'city',
			join_map => { 1 => 'entry' }, %o);
		my $m = $mixed->selectall_arrayref(city => 'Paris', sort_by => 'name');
		is_deeply([map { "$_->{name}:$_->{population}" } @{$m}], ['Bob:2000', 'Carol:2000'],
			"$backend: AmberDB joined to a delimited file by join_map");
	}

	# Key pushdown to an AmberDB secondary gives the same answer as a full read
	{
		my $j = Database::Join->new(databases => [$people, $extra], join_column => 'entry', backend => 'array');
		my $with = $j->selectall_arrayref(sort_by => 'entry');
		no warnings 'redefine';
		local *Database::Join::_understands_in = sub { 0 };
		is_deeply($j->selectall_arrayref(sort_by => 'entry'), $with, 'pushdown and full read agree');
	}

	# Default field names (no column_names)
	my $anon = Database::djamb_people->new(directory => $dir);
	my $aj = Database::Join->new(databases => [$anon, $extra], join_column => 'entry');
	is($aj->fetchrow_hashref('alice')->{field2}, 'London', 'default field names survive the join');

	# collision_prefix against an AmberDB column
	my $cp = Database::Join->new(databases => [$people, $extra, $people],
		join_column => 'entry', collision_prefix => { 2 => 'again' });
	ok(scalar(grep { /^again\./ } @{ $cp->columns }), 'collision_prefix applies to AmberDB columns');

	# AmberDB table reached through the host:path shorthand
	my $remote = Database::djamb_people->new(directory => "localhost:$dir", column_names => [qw(name city age)]);
	my $rj = Database::Join->new(databases => [$remote, $extra], join_column => 'entry');
	is($remote->{type}, 'AmberDB', 'AmberDB via host:path');
	is(keys_of($rj->selectall_arrayref(tier => 'gold')), 'alice', 'join over AmberDB via host:path');
};

done_testing();
