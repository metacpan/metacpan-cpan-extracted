#!perl -w

# AUTOLOAD must give the same answer whether a CSV file was slurped into
#	memory (it's no bigger than max_slurp_size) or is queried with SQL.
#
# Up to 0.58, on slurped data, a lookup with distinct or in scalar context:
#	used only one of the criteria, chosen by hash order, so
#	xref(town => 'Hampstead', state => 'London') could return someone in Kent;
#	returned only the first matching value, even in list context;
#	skipped values that are false, such as 0;
#	didn't match undef as IS NULL;
#	and with no_entry and no criteria, returned nothing.
# Each query here is run against the same file both ways, and the SQL answer is
#	taken as right, except that slurped distinct has always left out NULL

use strict;
use warnings;
use File::Spec;
use File::Temp qw(tempdir);
use Test::Most;
use Test::Warnings;

use lib 'lib';
use Database::Abstraction;

{
	package Database::places;
	use parent -norequire, 'Database::Abstraction';
}

my $dir = tempdir(CLEANUP => 1);
open(my $out, '>', File::Spec->catfile($dir, 'places.csv')) or BAIL_OUT("places.csv: $!");
print $out <<'EOF';
entry!country!state!town!xref!n
1!England!London!St John's Wood!I1!10
2!England!London!Hampstead!I2!9
3!England!Kent!Hampstead!I5!0
4!England!London!Hampstead!I3!
5!England!London!!I4!0
6!France!Ile-de-France!Paris!I6!2
EOF
close $out;

# Each is [ description, column, criteria ]
my @queries = (
	[ 'no criteria', 'town', {} ],
	[ 'one criterion', 'town', { state => 'London' } ],
	[ 'two criteria', 'xref', { town => 'Hampstead', state => 'London' } ],
	[ 'two criteria, the other state', 'xref', { town => 'Hampstead', state => 'Kent' } ],
	[ 'three criteria', 'xref', { country => 'England', state => 'London', town => 'Hampstead' } ],
	[ 'nothing matches', 'xref', { town => 'Hampstead', state => 'Ile-de-France' } ],
	[ 'numbers, 0 and NULL', 'n', {} ],
	[ 'numbers in one state', 'n', { state => 'London' } ],
	[ 'a value of 0', 'n', { state => 'Kent' } ],
	[ 'IS NULL', 'xref', { town => undef } ],
	[ 'IS NULL and another', 'xref', { n => undef, state => 'London' } ],
	[ 'a value containing %', 'town', { town => 'H%' } ],
	# Operators aren't matched in memory: both use the SQL
	[ '-in', 'xref', { state => { -in => [ 'Kent', 'Ile-de-France' ] } } ],
);

# Open the table, read in or not, and check which it was
sub table
{
	my %args = @_;

	%Database::Abstraction::defaults = ();
	my $table = Database::places->new(directory => $dir, %args);
	$table->country();	# opens the file
	return $table;
}

foreach my $no_entry(0, 1) {
	my $sql = table(max_slurp_size => 0, no_entry => $no_entry);
	my $slurped = table(no_entry => $no_entry);

	ok(!$sql->{'data'}, "no_entry => $no_entry: max_slurp_size => 0 isn't read into memory");
	ok($slurped->{'data'}, "no_entry => $no_entry: a small file is read into memory");

	foreach my $query(@queries) {
		my ($description, $column, $criteria) = @{$query};
		my $name = "no_entry => $no_entry, $description";

		# Slurped distinct has always left out NULL (t/edge_cases.t EC10)
		my @want = grep { defined } $sql->$column({ distinct => 1, %{$criteria} });
		my @got = $slurped->$column({ distinct => 1, %{$criteria} });
		is_deeply(\@got, \@want, "$name: distinct, the same as SQL")
			or diag(explain({ got => \@got, sql => \@want }));

		# In scalar context, which row SQL gives first isn't defined unless
		#	only one row matches, but both must give a value from a match
		my @matching = $sql->$column({ distinct => 1, %{$criteria} });
		my $one = $slurped->$column($criteria);
		if(scalar(@matching) == 0) {
			ok(!defined($one), "$name: scalar, nothing matches");
		} elsif(scalar(@matching) == 1) {
			is($one, $matching[0], "$name: scalar, the only match");
		} else {
			ok((grep { (defined($_) ? $_ : "\0undef") eq (defined($one) ? $one : "\0undef") } @matching), "$name: scalar, one of the matches");
		}
	}
}

# The examples given in the bug
my $slurped = table();
is_deeply([ $slurped->town({ distinct => 1, state => 'London' }) ], [ 'Hampstead', "St John's Wood" ], 'all the towns in London, not one of them');
is_deeply([ $slurped->xref({ distinct => 1, town => 'Hampstead', state => 'London' }) ], [ 'I2', 'I3' ], 'nobody from Hampstead in Kent');
is(scalar($slurped->n({ state => 'Kent' })), 0, 'a value of 0 is returned, not skipped');

# A backend with no DBI handle has no SQL to fall back to, so operators are
#	matched in memory rather than dying on the missing handle
SKIP: {
	skip('JSON::MaybeXS is not installed', 3) unless(eval { require JSON::MaybeXS; 1 });

	{
		package Database::jplaces;
		use parent -norequire, 'Database::Abstraction';
	}
	open(my $json, '>', File::Spec->catfile($dir, 'jplaces.json')) or BAIL_OUT("jplaces.json: $!");
	print $json JSON::MaybeXS::encode_json([
		{ entry => '1', state => 'London', town => 'Hampstead', xref => 'I2' },
		{ entry => '2', state => 'Kent', town => 'Hampstead', xref => 'I5' },
		{ entry => '3', state => 'London', town => 'Hampstead', xref => 'I3' },
	]);
	close $json;

	%Database::Abstraction::defaults = ();
	my $jplaces = Database::jplaces->new(directory => $dir);
	is_deeply([ $jplaces->xref({ distinct => 1, town => 'Hampstead', state => 'London' }) ], [ 'I2', 'I3' ], 'JSON: every criterion is used');
	is(scalar($jplaces->xref({ town => 'Hampstead', state => 'Kent' })), 'I5', 'JSON: scalar, every criterion is used');
	is_deeply([ $jplaces->xref({ distinct => 1, state => { -in => [ 'Kent' ] } }) ], [ 'I5' ], 'JSON: an operator is matched in memory');
}

# Without distinct, list context keeps one value for each row
is_deeply([ sort $slurped->xref({ state => 'London', town => 'Hampstead' }) ], [ 'I2', 'I3' ], 'without distinct, one for each row');

done_testing();
