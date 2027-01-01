# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs/;

# DBD::Pg reads all rows of a statement handle by the column types of its first run. The server refuses such a statement
# after a column got another type, but it does not know a statement that has no values. So the ORM does not keep that one.

do_for_all_dbs {
    my ($db, $set) = @_;
    skip_all "only PostgreSQL has this syntax" unless $set->{family} eq 'PostgreSQL';

    my $dbh = $db->connect;
    $dbh->do($_) for 'CREATE TABLE prices (id INTEGER PRIMARY KEY, price INTEGER)', 'INSERT INTO prices VALUES (1, 12)';
    my $orm    = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $prices = sub { [map { $_->field('price') } $orm->handle('prices')->no_cache->all] };
    is($prices->(), [12], "all() reads the table") for 1 .. 3;
    $dbh->do($_) for 'ALTER TABLE prices ALTER COLUMN price TYPE NUMERIC(10,2)', 'UPDATE prices SET price = 12.50';
    is($prices->(), ['12.50'], "all() returns the value as it is stored after its column got another type");
};

done_testing;
