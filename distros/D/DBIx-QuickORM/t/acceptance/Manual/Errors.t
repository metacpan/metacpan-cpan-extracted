# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/Errors.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    # CATCHING A DATABASE ERROR
    use Scalar::Util qw/blessed/;

    my $ann = $orm->insert(users => {name => 'Ann', email => 'ann@example.com'});

    my $ok = eval {
        $orm->insert(users => {name => 'Ann Again', email => 'ann@example.com'});    # the address is taken
        1;
    };
    my $err = $@;
    unless ($ok) {
        die $err unless blessed($err) && $err->isa('DBIx::QuickORM::Exception::DB');
        die $err unless ($err->kind // '') eq 'unique_violation';
        # tell the user the address is taken
    }

    ok(!$ok, "the duplicate email fails");
    isa_ok($err, ['DBIx::QuickORM::Exception::DB'], "with a database exception");

    # WHAT AN ERROR CARRIES
    my $kind      = $err->kind;         # 'unique_violation'
    my $state     = $err->state;        # '23505', when the driver reports a SQLSTATE
    my $native    = $err->native;       # the driver's own code
    my $text      = $err->errstr;       # the driver's message
    my $sql       = $err->statement;    # the INSERT that failed
    my $message   = "$err";             # DBI's message
    my $retriable = $err->retriable;    # 0 here

    is($kind,  'unique_violation', "the kind");
    is($state, '23505',            "the SQLSTATE");
    ok(defined $native, "the native code");
    like($text,    qr/duplicate key/,        "the driver's message");
    like($sql,     qr/^INSERT INTO "users"/, "the statement");
    like($message, qr/duplicate key/,        "the exception stringifies to DBI's message");
    is($retriable, 0, "a constraint violation is not retriable");

    # THE ORM'S OWN ERRORS
    my $croaked = !eval { $orm->insert(users => {nope => 1}); 1 };
    my $plain   = !ref($@);                                          # true: a plain string

    ok($croaked, "an unknown field croaks");
    ok($plain,   "with a plain string");

    # UNKNOWN ERRORS
    my $failed  = !eval { $orm->handle(\'SELECT * FROM no_such_table')->all; 1 };
    my $unknown = blessed($@) && !defined $@->kind;                                 # true for a missing table, a syntax error, or a lost connection

    ok($failed,  "a missing table is a database error");
    ok($unknown, "of no kind");
    is($@->retriable, undef, "and unknown retriability");

    # RETRYING
    my $other   = $db->connect;
    my $updates = 0;

    # The first run reads the row, then another session changes it before the update: under SERIALIZABLE a serialization failure.
    my $conflict = sub { $other->do("UPDATE posts SET views = $_[0] WHERE title = 'Hello'") if $_[1] =~ m/^UPDATE/ && !$updates++; return };
    my $watch    = on_execute { $conflict->(100, $_[0]) };

    my $post_id = $orm->insert(posts => {user_id => $ann->field('id'), title => 'Hello'})->field('id');

    $orm->txn(
        isolation => 'serializable',    # a conflicting write is then a serialization failure
        retry     => 3,                 # runs the whole block again, in a new transaction, up to 3 more times
        sub {
            my $post = $orm->find(posts => $post_id);
            $post->update({views => $post->field('views') + 1});
        },
    );

    undef $watch;
    is($updates,                                                  2,   "the first run hit a serialization failure, and the block ran again");
    is($orm->find(posts => $post_id, cache => 0)->field('views'), 101, "the second run saw the other session's value");

    # AFTER AN ERROR IN A TRANSACTION
    my $txn = $orm->txn;
    my $dup = !eval { $orm->insert(users => {name => 'Dup', email => 'ann@example.com'}); 1 };
    $txn->rollback;    # after an error only a rollback works

    # a savepoint keeps the outer transaction going
    $orm->txn(sub {
        my $ok = eval {
            $orm->txn(sub { $orm->insert(users => {name => 'Dup', email => 'ann@example.com'}) });
            1;
        };
        unless ($ok) {
            my $err = $@;
            die $err unless blessed($err) && $err->isa('DBIx::QuickORM::Exception::DB');
            die $err unless ($err->kind // '') eq 'unique_violation';
        }
        $orm->insert(users => {name => 'Bob'});    # the transaction goes on
    });

    ok($dup, "the duplicate fails inside the transaction");
    is([map { $_->field('name') } $orm->handle('users')->order_by('id')->all], ['Ann', 'Bob'], "a savepoint takes the error and the transaction commits the rest");
};

done_testing;
