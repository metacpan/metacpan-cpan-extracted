#!perl -w

# Database::Abstraction 0.60 reads tables from .zip archives.  This checks
# that such tables work as members of a Database::Join: csv.zip, db.zip,
# <name>.zip and filename => 'x.zip', alone and mixed with plain files, over
# every join type and backend, with key pushdown, and the error paths.

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use Readonly;
use Test::Most;
use Test::Needs { 'Database::Abstraction' => '0.60', 'IO::Compress::Zip' => 0 };

use IO::Compress::Zip qw(zip $ZipError);

use Database::Join;

Readonly::Scalar my $JC => 'entry';

{ package Database::djzip_people; our @ISA = ('Database::Abstraction'); }
{ package Database::djzip_extra;  our @ISA = ('Database::Abstraction'); }
{ package Database::djzip_plain;  our @ISA = ('Database::Abstraction'); }

# Write a zip archive holding one member
sub write_zip {
	my ($dir, $archive, $member, @lines) = @_;
	my $path = File::Spec->catfile($dir, $archive);
	my $data = join '', map { "$_\n" } @lines;
	zip(\$data => $path, Name => $member) or die "zip failed: $ZipError";
	return $path;
}

sub write_csv {
	my ($dir, $name, @lines) = @_;
	open(my $fh, '>', File::Spec->catfile($dir, "$name.csv")) or die $!;
	print $fh map { "$_\n" } @lines;
	close $fh or die $!;
	return;
}

sub keys_of { return join ',', map { $_->{$JC} } @{ $_[0] } }

# Equal-width numbers: untyped values compare as text
my @PEOPLE = ('entry!name!city!age', 'alice!Alice!London!42', 'bob!Bob!Paris!17',
	'carol!Carol!Paris!19', 'dave!Dave!Oslo!55');
my @EXTRA  = ('entry!tier', 'alice!gold', 'bob!silver', 'erin!bronze');

my $dir = tempdir(CLEANUP => 1);
write_zip($dir, 'djzip_people.csv.zip', 'people.csv', @PEOPLE);
write_zip($dir, 'djzip_extra.csv.zip',  'extra.csv',  @EXTRA);

my $people = Database::djzip_people->new(directory => $dir);
my $extra  = Database::djzip_extra->new(directory => $dir);

# ------------------------------------------------------------------ single
subtest 'a zipped table on its own' => sub {
	is(keys_of($people->selectall_arrayref(sort_by => $JC)), 'alice,bob,carol,dave', 'rows read from csv.zip');
	is_deeply([sort @{ $people->columns }], [qw(age city entry name)], 'columns read from csv.zip');
};

# ----------------------------------------------------- zip joined with zip
for my $backend (qw(array sqlite auto)) {
	subtest "csv.zip joined with csv.zip ($backend)" => sub {
		my $j = Database::Join->new(databases => [$people, $extra], join_column => $JC, backend => $backend);
		is_deeply([sort @{ $j->columns }], [qw(age city entry name tier)], 'merged columns');

		my $left = $j->selectall_arrayref(sort_by => $JC);
		is(keys_of($left), 'alice,bob,carol,dave', 'left join keeps primary keys');
		is((grep { $_->{$JC} eq 'alice' } @{$left})[0]{tier}, 'gold', 'secondary column merged');
		is((grep { $_->{$JC} eq 'dave' } @{$left})[0]{tier}, undef, 'unmatched row has no tier');
		is($j->count, 4, 'count');
		is($j->fetchrow_hashref('bob')->{name}, 'Bob', 'fetchrow_hashref');

		is(keys_of($j->selectall_arrayref(city => 'Paris', sort_by => $JC)), 'bob,carol', 'criterion on primary');
		is(keys_of($j->selectall_arrayref(tier => 'silver')), 'bob', 'criterion on secondary acts as inner');

		# Operator criteria need a DBI handle, which only the SQLite backend has
		if ($backend eq 'sqlite') {
			is(keys_of($j->selectall_arrayref(age => { '>' => 40 }, sort_by => $JC)), 'alice,dave', 'operator criterion');
			is(keys_of($j->selectall_arrayref($JC => { IN => [qw(bob dave)] }, sort_by => $JC)), 'bob,dave', 'IN list');
		}

		my $inner = Database::Join->new(databases => [$people, $extra], join_column => $JC,
			join_type => 'inner', backend => $backend);
		is(keys_of($inner->selectall_arrayref(sort_by => $JC)), 'alice,bob', 'inner join');

		my $outer = Database::Join->new(databases => [$people, $extra], join_column => $JC,
			join_type => 'outer', backend => $backend);
		is(keys_of($outer->selectall_arrayref(sort_by => $JC)), 'alice,bob,carol,dave,erin', 'outer join');
	};
}

# --------------------------------------------------- zip joined with plain
subtest 'csv.zip joined with an unzipped csv' => sub {
	my $plain_dir = tempdir(CLEANUP => 1);
	write_csv($plain_dir, 'djzip_plain', 'entry!population', 'alice!100', 'carol!300');
	my $plain = Database::djzip_plain->new(directory => $plain_dir);

	for my $order ([$people, $plain], [$plain, $people]) {
		my $j = Database::Join->new(databases => $order, join_column => $JC, join_type => 'inner');
		is(keys_of($j->selectall_arrayref(sort_by => $JC)), 'alice,carol', 'inner join, either order');
	}
	my $j = Database::Join->new(databases => [$people, $plain], join_column => $JC);
	is((grep { $_->{$JC} eq 'carol' } @{ $j->selectall_arrayref })[0]{population}, 300, 'plain column merged');
};

# --------------------------------------------------------- other zip names
subtest 'other zip archive names' => sub {
	my $d = tempdir(CLEANUP => 1);
	write_zip($d, 'djzip_people.db.zip', 'anything.csv', @PEOPLE);
	my $db = Database::djzip_people->new(directory => $d);
	is(keys_of($db->selectall_arrayref(sort_by => $JC)), 'alice,bob,carol,dave', 'name.db.zip');

	my $d2 = tempdir(CLEANUP => 1);
	write_zip($d2, 'djzip_people.zip', 'people.csv', @PEOPLE);
	my $bare = Database::djzip_people->new(directory => $d2);
	is(keys_of($bare->selectall_arrayref(sort_by => $JC)), 'alice,bob,carol,dave', 'name.zip');

	my $d3 = tempdir(CLEANUP => 1);
	write_zip($d3, 'archive_of_extra.zip', 'extra.csv', @EXTRA);
	my $named = Database::djzip_extra->new(directory => $d3, filename => 'archive_of_extra.zip');
	is(keys_of($named->selectall_arrayref(sort_by => $JC)), 'alice,bob,erin', 'filename => x.zip');

	my $j = Database::Join->new(databases => [$db, $named], join_column => $JC);
	is((grep { $_->{$JC} eq 'bob' } @{ $j->selectall_arrayref })[0]{tier}, 'silver', 'join across two zip naming styles');
};

# ------------------------------------------------ filters, prefix, add_database
subtest 'zip tables with Database::Join options' => sub {
	my $j = Database::Join->new(databases => [$people, $extra], join_column => $JC,
		filters => { 0 => { city => 'Paris' } });
	is(keys_of($j->selectall_arrayref(sort_by => $JC)), 'bob,carol', 'filters on a zipped primary');

	my $r = Database::Join->new(databases => [$people, $extra], join_column => $JC,
		remove_columns => ['age']);
	ok(!exists $r->selectall_arrayref->[0]{age}, 'remove_columns');

	my $cp = Database::Join->new(databases => [$people, $extra, $people], join_column => $JC,
		collision_prefix => { 2 => 'again' });
	ok(scalar(grep { /^again\./ } @{ $cp->columns }), 'collision_prefix');

	my $a = Database::Join->new(databases => [$people], join_column => $JC);
	$a->add_database($extra);
	is((grep { $_->{$JC} eq 'alice' } @{ $a->selectall_arrayref })[0]{tier}, 'gold', 'add_database');
};

# ------------------------------------------------------------ key pushdown
subtest 'key pushdown to a zipped secondary' => sub {
	my $j = Database::Join->new(databases => [$people, $extra], join_column => $JC, backend => 'array');
	my $with = $j->selectall_arrayref(sort_by => $JC);
	no warnings 'redefine';
	local *Database::Join::_understands_in = sub { 0 };
	is_deeply($j->selectall_arrayref(sort_by => $JC), $with, 'pushdown and full read agree');
};

# ------------------------------------------------------------ sqlite cache
subtest 'SQLite cache with zipped sources' => sub {
	my $j = Database::Join->new(databases => [$people, $extra], join_column => $JC, backend => 'sqlite');
	my $first = $j->selectall_arrayref(sort_by => $JC);
	is_deeply($j->selectall_arrayref(sort_by => $JC), $first, 'second query (cache reused) agrees');
	lives_ok { $j->updated } 'updated() works for a zipped source';
};

# ------------------------------------------------------------- error paths
subtest 'bad zip archives' => sub {
	my $d = tempdir(CLEANUP => 1);
	open(my $fh, '>', File::Spec->catfile($d, 'djzip_people.csv.zip')) or die $!;
	print $fh "entry!name\nalice!Alice\n";	# plain text, not a zip
	close $fh;
	my $bad = Database::djzip_people->new(directory => $d);
	throws_ok { Database::Join->new(databases => [$bad], join_column => $JC)->selectall_arrayref }
		qr/cannot read|zip/i, 'a file that is not a zip croaks and is not read as text';

	my $d2 = tempdir(CLEANUP => 1);
	write_zip($d2, 'djzip_people.csv.zip', 'people.csv', @PEOPLE);
	my $small = Database::djzip_people->new(directory => $d2, max_zip_size => 10);
	throws_ok { $small->selectall_arrayref } qr/expands to more than 10 bytes/, 'max_zip_size is enforced';
};

done_testing();
