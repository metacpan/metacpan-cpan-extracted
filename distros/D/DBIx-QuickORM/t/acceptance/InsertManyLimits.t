# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs on_execute/;

# insert_many() splits statements by size where the database limits a statement's bytes (MySQL and MariaDB, under
# max_allowed_packet), and skips its savepoint inside a transaction when given savepoint => 0.

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};
    my $mysql  = $family eq 'MySQL' || $family eq 'MariaDB';

    # A small packet on the throwaway server: new connections read 16384, so a statement holds 8192 bytes.
    $db->connect->do('SET GLOBAL max_allowed_packet = 16384') if $mysql;
    $db->connect->do('CREATE TABLE notes (id INTEGER NOT NULL PRIMARY KEY, body ' . ($mysql ? 'LONGTEXT' : 'TEXT') . ')');

    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $dbh = $orm->connection->dbh;
    my $statements;
    my $count = sub { $statements->{uc $1}++ if $_[0] =~ m/^\s*(INSERT|SAVEPOINT)\b/i };
    my $guard = on_execute { $count->($_[0]) };
    $dbh->{Callbacks} = {do => sub { $count->($_[1]); return }};    # savepoints go through do()
    my $wipe = sub { $dbh->do('DELETE FROM notes'); $statements = {} };

    subtest byte_limit => sub {
        my $limit = $orm->connection->dialect->byte_limit;
        if   ($mysql) { is($limit, 8192,  "$family: half of max_allowed_packet") }
        else          { is($limit, undef, "$family: no byte limit") }
    };

    subtest split_by_size => sub {
        $wipe->();
        my @rows = map { {id => $_, body => 'x' x 1000} } 1 .. 20;
        is($orm->insert_many(notes => \@rows, count => 1),      20, "every row goes in");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM notes'), 20, "and is stored");
        if ($mysql) { ok($statements->{INSERT} > 1, "$family: rows of about 2000 bytes each take several statements ($statements->{INSERT})") }
        else        { is($statements->{INSERT}, 1, "$family: one statement, since only the bind limit applies") }

        return unless $mysql;

        $wipe->();
        @rows = ({id => 1, body => 'a'}, {id => 2, body => 'b' x 6000}, {id => 3, body => 'c'});
        $orm->insert_many(notes => \@rows, count => 1);
        is($statements->{INSERT}, 3, "a row too big to share a statement goes alone, and the rows around it get their own");
    };

    subtest savepoint => sub {
        skip_all "$family has no savepoints" unless $orm->connection->dialect->supports_savepoints;
        $wipe->();
        $orm->txn(sub { $orm->insert_many(notes => [{id => 1}, {id => 2}], count => 1) });
        is($statements->{SAVEPOINT}, 1, "inside a transaction insert_many() takes a savepoint");

        $wipe->();
        $orm->txn(sub { $orm->insert_many(notes => [{id => 1}, {id => 2}], count => 1, savepoint => 0) });
        is($statements->{SAVEPOINT},                            undef, "savepoint => 0 skips it");
        is($dbh->selectrow_array('SELECT COUNT(*) FROM notes'), 2,     "and the rows go in");

        $wipe->();
        $orm->handle('notes')->insert_many([{id => 3}], savepoint => 0);
        is($dbh->selectrow_array('SELECT COUNT(*) FROM notes'), 1, "a handle passes it on, and outside a transaction it changes nothing");
    };

    # Last, since the server drops the connection that sent the oversized packet.
    subtest too_big => sub {
        skip_all "$family has no byte limit" unless $mysql;
        $wipe->();
        my $ok;
        my $warned = warnings {
            $ok = eval { $orm->insert_many(notes => [{id => 1, body => 'a'}, {id => 2, body => 'z' x 20000}], count => 1); 1 }
        };
        like($warned, [qr/Rolling back the transaction .* failed/], "the rollback on the dropped connection fails, with a warning");
        ok(!$ok, "a row too big for the packet is still sent, and the database refuses it");
        is($db->connect->selectrow_array('SELECT COUNT(*) FROM notes'), 0, "and no row went in");
    };
};

done_testing;
