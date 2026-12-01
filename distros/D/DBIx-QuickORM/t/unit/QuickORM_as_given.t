# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;
use DBIx::QuickORM::Test qw/on_execute/;

use DBI;
use DBIx::QuickORM;

my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
$dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT NOT NULL, email TEXT, created TEXT NOT NULL DEFAULT 'then')");

my $orm = DBIx::QuickORM->new(dbh => $dbh);

my @sql;
my $guard = on_execute { push @sql => $_[0] };
my $hal   = $orm->insert(users => {name => 'Hal'}, as_given => 1);
my %given  = %{$hal->row_data};
my @insert = @sql;
@sql = ();
my $created = $hal->field('created');
undef $guard;

is(scalar(@insert), 1, "as_given runs one statement");
like($insert[0], qr/^\s*INSERT\b.*RETURNING\s+"?id"?\s*$/is, "an insert that returns only the primary key");
is(\%given, {id => T(), name => 'Hal'}, "The row holds the fields as sent, plus the new key");
ok(!$orm->is_canon(users => $hal), "and is not canonical");

is($created, 'then', "Reading a field not sent fetches it");
is(scalar(@sql), 1, "with one query");
like($sql[0], qr/^\s*SELECT\b.*\bcreated\b/is, "for that field");
unlike($sql[0], qr/\b(?:email|name)\b/, "and no other field besides the key");

done_testing;
