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

subtest with_returning => sub {
    my @sql;
    my $guard = on_execute { push @sql => $_[0] };
    my $ivy   = $orm->insert(users => {name => 'Ivy'}, read_back => ['as_given']);
    undef $guard;

    is(scalar(@sql), 1, "as_given runs one statement");
    like($sql[0], qr/^\s*INSERT\b.*RETURNING "id"\z/is, "an insert that reads back only the generated key");
    is($ivy->row_data, {id => T(), name => 'Ivy'}, "The row holds the key and the fields as sent");
    ok($orm->is_canon(users => $ivy), "and is canonical");
};

subtest without_returning => sub {
    my $mock = mock 'DBIx::QuickORM::Dialect::SQLite' => (override => [supports_returning_insert => sub { 0 }]);

    my @sql;
    my $guard  = on_execute { push @sql => $_[0] };
    my $hal    = $orm->insert(users => {name => 'Hal'}, read_back => ['as_given']);
    my %given  = %{$hal->row_data};
    my @insert = @sql;
    @sql = ();
    my $created = $hal->field('created');
    undef $guard;

    is(scalar(@insert), 1, "as_given runs one statement");
    unlike($insert[0], qr/RETURNING/i, "with no RETURNING");
    is(\%given, {id => T(), name => 'Hal'}, "The row holds the fields as sent, plus the new key");
    ok($orm->is_canon(users => $hal), "and is canonical, since the key is known");

    is($created,     'then', "Reading a field not sent fetches it");
    is(scalar(@sql), 1,      "with one query");
    like($sql[0], qr/^\s*SELECT\b.*\bcreated\b/is, "for that field");
};

done_testing;
