# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Txn.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm   = DBIx::QuickORM->new(connect => sub { $db->connect });
    my $named = sub { $orm->handle('users')->where({name => $_[0]})->count };

    # SYNOPSIS
    {
        my $txn = $orm->txn;
        $orm->insert(users => {name => 'Carol'});
        $txn->commit;

        $orm->txn(sub {
            my $txn = shift;
            $orm->insert(users => {name => 'Temp'});
            $txn->rollback;
        });
    }
    is($named->('Carol'), 1, "commit");
    is($named->('Temp'),  0, "a block can roll back");

    # commit
    my $user = $orm->insert(users => {name => 'Ann'});
    {
        my $txn = $orm->txn;
        $orm->insert(posts => {user_id => $user->field('id'), title => 'Hello'});
        $txn->commit;
    }
    is($orm->handle('posts')->count, 1, "the post is committed");

    # rollback
    {
        my $outer = $orm->txn;
        $orm->insert(users => {name => 'Kept'});

        my $inner = $orm->txn;    # a savepoint
        $orm->insert(users => {name => 'Dropped'});
        $inner->rollback;

        $outer->commit;           # 'Kept' only
    }
    is($named->('Kept'),    1, "the outer transaction commits");
    is($named->('Dropped'), 0, "without the savepoint's work");

    # opened_at
    {
        my $txn = $orm->txn;
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings => @_ };
        warn "Still open: " . $txn->opened_at;
        like(\@warnings, [qr/^Still open: \S+ line \d+/], "opened_at names the file and line");
        $txn->rollback;
    }
};

done_testing;
