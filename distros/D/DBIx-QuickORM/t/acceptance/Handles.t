# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs on_execute/;
use DBIx::QuickORM::Value qw/raw sql/;

my %BLOB = (PostgreSQL => 'BYTEA', MySQL => 'VARBINARY(20)', MariaDB => 'VARBINARY(20)', SQLite => 'BLOB', DuckDB => 'BLOB');

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE people (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20), age INTEGER, bio VARCHAR(50))");
    $dbh->do("CREATE TABLE blobs (id INTEGER NOT NULL PRIMARY KEY, data $BLOB{$family})");
    $dbh->do("CREATE TABLE marks (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20))");
    $dbh->do("CREATE TABLE nokey (name VARCHAR(20))");
    $dbh->do("CREATE TABLE pairs (u CHAR(36) NOT NULL, n INTEGER NOT NULL, PRIMARY KEY (u, n))");

    my $orm = DBIx::QuickORM->new(
        dbh       => $dbh,
        row_class => undef,
        omit      => {people => ['bio']},
        types     => {pairs  => {u => 'UUID'}},
    );
    my $people = $orm->handle('people');
    my $q      = $orm->connection->dialect->quote_char;

    subtest insert_and_find => sub {
        $people->insert({id => $_, name => "p$_", age => $_ * 10, bio => "bio $_"}) for 1 .. 5;
        my $three = $people->find(3);
        is($three, {id => 3, name => 'p3', age => 30}, "find reads the default fields");
        ok($orm->is_canon(people => $three), "and the row is canon");
        is($people->refresh_row({id => 3}, fields => ['bio'])->{bio}, 'bio 3', "refresh_row fills in the table");
    };

    subtest find_with_fields => sub {
        $orm->clear_cache;
        my $named = $people->fields(['name']);
        is($named->find(1),                     {id => 1, name => 'p1'},   "find() reads the handle's fields() and the primary key");
        is($people->fields(['bio'])->find(2),   {id => 2, bio => 'bio 2'}, "also a field that other reads omit");
        is($named->find(3, fields => ['age']),  {id => 3, age => 30},      "The fields option of the call wins");
        is($named->find([4]),                   {id => 4, name => 'p4'},   "A key given as an arrayref works the same");
        is($named->find({id => 5}, cache => 0), {id => 5, name => 'p5'},   "and so does a hashref, with cache => 0");
        is($named->find_many([1, 4]), [{id => 1, name => 'p1'}, {id => 4, name => 'p4'}], "find_many() returns the same fields");

        my $full = $people->find(1, cache => 0);
        my $n    = 0;
        my $on   = on_execute { $n++ };
        is($named->find(1), $full, "A row in the row cache that has the fields comes back whole");
        is($n,              0,     "without a query");
        undef $on;

        like(
            dies { $people->fields({people => [count => '*']})->find(1) },
            qr/^find\(\) reads a table row, so the handle cannot have computed fields at \Q${\__FILE__}\E line /,
            "A handle with computed fields croaks",
        );
    };

    subtest fetch => sub {
        my $ids = sub { [map { $_->{id} } $_[0]->all] };
        is($ids->($people->order_by('id')),                                         [1 .. 5],                           "all, in order");
        is($ids->($people->where({age => {'>' => 25}})->order_by({-desc => 'id'})), [5, 4, 3],                          "where and a descending order");
        is($ids->($people->order_by('id')->limit(2)->offset(1)),                    [2, 3],                             "limit and offset");
        is($ids->($people->order_by('id')->offset(3)),                              [4, 5],                             "offset alone");
        is($people->where({name => 'p2'})->only,                                    {id => 2, name => 'p2', age => 20}, "only");
        is($people->where({name => 'none'})->only,                                  undef,                              "only is undef with no rows");
        is($people->order_by('id')->first->{id},                                    1,                                  "first");
        is($people->order_by('id')->last->{id},                                     5,                                  "last");

        my $it = $people->order_by('id')->iter;
        my @seen;
        while (my $r = $it->next) { push @seen => $r->{id} }
        is(\@seen, [1 .. 5], "iter walks every row");

        is($people->fields(['name'])->where({id => 1})->only, {id => 1, name => 'p1'}, "A subset lacking fields the held row has replaces it");
        $orm->clear_cache;
        is($people->fields(['bio'])->where({id => 1})->only, {id => 1, bio => 'bio 1'}, "fields selects only those, with the primary key");
    };

    subtest one_query_per_handle => sub {
        my $runs  = 0;
        my $watch = on_execute { $runs++ if $_[0] =~ m/\bpeople\b/ };
        my $h     = $people->order_by('id');

        is($h->first->{id},            1,        "first runs the query");
        is([map { $_->{id} } $h->all], [1 .. 5], "all");
        is($h->last->{id},             5,        "last");
        ok($h->ready, "ready");
        is($runs, 1, "the handle's reading methods share one query");

        my ($one, $two) = ($h->iter, $h->iter);
        ok($one != $two, "iter returns a new iterator each call");
        is($runs,            1, "over the handle's one query");
        is($one->next->{id}, 1, "starting at the first row");
        is($one->next->{id}, 2, "each iterator");
        is($two->next->{id}, 1, "at its own position");

        is($h->next->{id},   1, "next on the handle walks its own iterator");
        is($h->next->{id},   2, "keeping its position");
        is($one->next->{id}, 3, "apart from the iterators'");
        $h->reset;
        is($h->next->{id}, 1, "reset on the handle rewinds it");
        is($runs,          1, "still one query");

        is(scalar(@{[$h->limit(10)->all]}), 5, "a modifier's new handle");
        is($runs,                           2, "runs its own query");
        $h->all;
        is($runs, 2, "while the original keeps its rows");

        $h->clear;
        is($runs,            2, "clear sends nothing");
        is($h->next->{id},   1, "the next read starts over");
        is($runs,            3, "with the query sent again");
        is($two->next->{id}, 2, "an iterator from before clear keeps its rows");
        is($runs,            3, "without a query");
    };

    subtest one_and_only => sub {
        my @sql;
        my $watch = on_execute { push @sql => $_[0] if $_[0] =~ m/\bpeople\b/ };
        my $h     = $people->order_by('id');

        is($h->one->{id}, 1, "one returns a row");
        is($h->one->{id}, 1, "the same row again");
        is(scalar(@sql),  1, "from one query");
        like($sql[0], qr/LIMIT 1\b/, "capped at one row");

        @sql = ();
        is($h->first->{id}, 1, "first after one");
        is(scalar(@sql),    1, "sends the whole query");
        unlike($sql[0], qr/LIMIT/, "with no cap");
        is($h->one->{id}, 1, "one after that");
        is(scalar(@sql),  1, "reads the cached result set");

        @sql = ();
        my $all = $people->order_by('id');
        $all->all;
        is($all->one->{id}, 1, "one after all");
        is(scalar(@sql),    1, "sends no query of its own");

        @sql = ();
        is($people->order_by('id')->offset(2)->one->{id}, 3, "one keeps the offset");
        like($sql[0], qr/LIMIT 1 OFFSET 2\b/, "in the query");
        is($people->order_by('id')->limit(3)->one->{id}, 1, "and caps a larger limit");
        like($sql[1], qr/LIMIT 1\b/, "at one row");

        @sql = ();
        is($people->limit(0)->one,                undef, "With limit(0), one returns undef");
        is($people->limit(0)->only,               undef, "and so does only");
        is(scalar(@sql),                          0,     "without a query");
        is($people->where({name => 'none'})->one, undef, "With no rows, one returns undef");

        @sql = ();
        my $two = $people->where({id => {'<=' => 2}});
        like(dies { $two->only }, qr/only\(\) found more than one row/, "only croaks if there is more than one row");
        like($sql[0],             qr/LIMIT 2\b/,                        "fetching at most two");
        like(dies { $two->only }, qr/only\(\) found more than one row/, "and croaks again");
        is(scalar(@sql), 1, "without another query");

        @sql = ();
        my $bob = $people->where({name => 'p2'});
        is($bob->only->{id},                              2, "only returns the only row");
        is($bob->only->{id},                              2, "again");
        is(scalar(@sql),                                  1, "from one query");
        is($bob->one->{id},                               2, "one keeps its own row");
        is(scalar(@sql),                                  2, "so it sends its own query");
        is($bob->only->{id},                              2, "and only still reads its own");
        is(scalar(@sql),                                  2, "with no query");
        is($people->order_by('id')->limit(1)->only->{id}, 1, "With limit(1), only returns the one row the limit leaves");
        like($sql[2], qr/LIMIT 1\b/, "capped at one row");

        @sql = ();
        my $cached = $people->order_by('id');
        $cached->all;
        like(dies { $cached->only }, qr/only\(\) found more than one row/, "only croaks on a cached result set with more than one row");
        is(scalar(@sql), 1, "without a query of its own");

        @sql = ();
        $bob->clear;
        is($bob->only->{id}, 2, "after clear, only");
        is($bob->one->{id},  2, "and one");
        is(scalar(@sql),     2, "send their queries again");

        @sql = ();
        my $mod = $bob->order_by('id');
        is($mod->one->{id}, 2, "A modifier's new handle");
        is(scalar(@sql),    1, "sends its own query");
    };

    subtest string_where => sub {
        my $ids = sub { [sort map { $_->{id} } $_[0]->all] };
        is($ids->($people->where('id > 3')->and({name => 'p4'})),                                    [4],       "A plain-string where is raw SQL under and");
        is($ids->($people->where('id > 3')->or({name => 'p1'})),                                     [1, 4, 5], "and under or");
        is($ids->($people->where({name => 'p1'})->or('id > 3')),                                     [1, 4, 5], "on either side");
        for my $or ('id = 3 OR id = 4', \'id = 3 OR id = 4', \['id = ? OR id = ?', [id => 3], [id => 4]], sql('id = 3 OR id = 4')) {
            my $form = ref($or) ? ref($or) : 'a string';
            is($ids->($people->where({id => 3})->and($or)), [3], "and() keeps the OR in its own condition, given as $form");
            is($ids->($people->where($or)->and({id => 3})), [3], "on either side, given as $form");
        }
        is($ids->($people->where('id > 3')->and('id < 5')),                                          [4],       "and as both sides");
        is($ids->($people->where('id = 1 OR id = 2')->and({name => 'p2'})),                          [2],       "A raw side stays grouped: its OR does not escape and");
        is($ids->($people->where(sql('id = ? OR id = ?', 1, 2))->and({name => 'p2'})),               [2],       "and so does an sql() side");
        is($ids->($people->where(sql('id = ? OR id = ?', 1, 2))->or({name => 'p5'})),                [1, 2, 5], "under or too");
        is($ids->($people->where({name => 'p5'})->or('id = 1 OR id = 2')->and({age => 20})),         [2],       "and when nested again");
        is($ids->($people->where(\['id = ? OR id = ?', [id => 1], [id => 2]])->and({name => 'p2'})), [2],       "and so does a \\[...] side");
        is($ids->($people->where('')),                                                               [1 .. 5],  "An empty-string where is no where");
        is($ids->($people->where({id => 1})->and('')),                                               [1],       "An empty-string condition drops out of and");
        is($ids->($people->where({id => 1})->and(\'')),                                              [1],       "and so does a reference to one");
        is($ids->($people->where({id => 1})->or(\'')),                                               [1],       "which drops out of or() too");
        like(dies { my $x = $people->where('')->or({id => 1}) }, qr/^or\(\) needs a where/, "or on an empty-string where croaks");
    };

    # SQLite reads a name in double quotes as a string if no column has that name.
    subtest misspelled_field => sub {
        my $rows   = sub { $dbh->selectall_arrayref('SELECT id, name, age FROM people ORDER BY id') };
        my $before = $rows->();
        my $typo   = $people->where({nmae => {'!=' => 'p1'}});
        my %calls  = (
            'where()'                     => sub { $typo->all },
            'where() with a plain value'  => sub { $people->where({nmae => 'p1'})->all },
            'where() with undef'          => sub { $people->where({nmae => {'!='    => undef}})->all },
            'where() with a list'         => sub { $people->where({nmae => {-not_in => ['p1']}})->all },
            'where() on a query'          => sub { $orm->handle(\'SELECT id, name FROM people')->where({nmae => {'!=' => 'p1'}})->all },
            'and()'                       => sub { $people->where({id => 1})->and({nmae => {'!=' => 'p1'}})->all },
            'count()'                     => sub { $typo->count },
            'order_by()'                  => sub { $people->order_by('nmae')->all },
            'order_by() with a direction' => sub { $people->order_by({-desc => 'nmae'})->all },
            'having()'                    => sub { $people->group_by('age')->fields({age => 'age', people => [count => '*']})->having({poeple => {'>' => 9}})->all },
            'update()'                    => sub { $typo->update({age => 1}) },
            'delete()'                    => sub { $typo->delete },
            'delete() with mark_deleted'  => sub { $typo->delete(mark_deleted => 1) },
        );
        for my $call (sort keys %calls) {
            isa_ok(dies { $calls{$call}->() }, ['DBIx::QuickORM::Exception::DB'], "$call dies when no field has the name");
        }
        is($rows->(), $before, "No row was changed or deleted");
    };

    # SQL::Abstract reads -or and -and at the start of a list as an operator. A list from a request can hold them.
    subtest list_of_an_operator_name => sub {
        my $rows   = sub { $dbh->selectall_arrayref('SELECT id, name, age FROM people ORDER BY id') };
        my $before = $rows->();
        for my $text (qw/-or -and -OR/) {
            my %wheres = (
                'a list'                   => {name => [$text]},
                'a list under an operator' => {name => {'=' => [$text]}},
                'a list in an -or'         => {-or  => [{name => [$text]}, {id => 99}]},
                'a list in pairs'          => [name => [$text]],
            );
            for my $form (sort keys %wheres) {
                my $h = $people->where($wheres{$form});
                is([$h->all],               [], "With '$text' in $form, no row matches");
                is([$h->arrays_as_or->all], [], "nor with arrays_as_or()");
                is($h->count,               0,  "count() finds none");
                ok(!$h->update({age => 1}), "update() changes none");
                ok(!$h->delete,             "and delete() removes none");
            }
            is([$people->group_by('name')->having({name => [$text]})->all], [], "having() finds no group for ['$text']");
        }
        is($rows->(), $before, "The table is unchanged");

        $people->insert({id => 6, name => '-or', age => 60});
        my $ids = sub { [map { $_->{id} } $people->where(shift)->order_by('id')->all] };
        is($ids->({name => ['-or']}),                           [6],    "A row with that text is found");
        is($ids->({name => {-in => ['-or', 'p1']}}),            [1, 6], "Under -in the text is a value in every list");
        is($ids->({name => {-in => ['-and']}}),                 [],     "and a list of only -and does not look for -or too");
        is($people->where({name => ['-or']})->delete,           1,      "The row is deleted");
        is($ids->({name => [-or => 'p1', 'p2']}),               [1, 2], "With values after it, -or is still an operator");
        is($ids->({age => [-and => {'>' => 10}, {'<' => 40}]}), [2, 3], "and so is -and");
    };

    subtest count => sub {
        is($people->count, 5, "count counts every row");
        is($people->where({age => {'<' => 30}})->count,           2, "or the rows matching the where");
        is($people->where({age => {'<' => 30}})->limit(1)->count, 2, "ignoring the limit");
    };

    subtest queries => sub {
        my $h = $orm->handle(\["SELECT id, name FROM people WHERE age > ? ORDER BY id DESC", 30]);
        is([map { $_->{id} } $h->all], [5, 4], "A query runs as written, with its binds and order");
        ok(!$orm->is_canon(people => $h->first), "its rows are never canon");
        is([map { $_->{name} } $h->where({id => 4})->all], ['p4'], "and becomes a subquery under a where");
        is($h->count,                                      2,      "count works on a query");
        like(dies { $h->insert({id => 9}) }, qr/needs a handle on a table, not a query/, "a query cannot be written through");

        my $noted = $orm->handle(\"SELECT id, name FROM people WHERE id < 4 -- the first three");
        my $two   = $orm->handle(\"SELECT id FROM people WHERE id < 3 -- the first two");
        is($noted->count,                                3, "count() works on SQL that ends in a comment");
        is($noted->order_by({-desc => 'id'})->one->{id}, 3, "one() too");
        is($noted->where({name => 'p2'})->only->{id},    2, "and only(), under a where");
        is($people->where({id => $two})->count,          2, "and a subquery in where()");
    };

    subtest write_through_a_handle => sub {
        skip_all "PostgreSQL, MySQL and MariaDB only" unless $family =~ m/^(?:PostgreSQL|MySQL|MariaDB)$/;
        my $before = $dbh->selectrow_array('SELECT age FROM people WHERE id = 1');
        my $sql    = 'UPDATE people SET age = age + 1 WHERE id = 1';
        my $err    = dies { $orm->handle(\$sql)->all };
        like($err, qr/^The database ran the SQL, but the SQL returned no rows to read\. If the SQL writes, its changes are made/, "SQL that writes croaks on a handle, and the message says that it ran");
        like($err, qr/Send such SQL with do\(\) on the ORM instead of handle\(\)/,                                                "and which method to use");
        is($dbh->selectrow_array('SELECT age FROM people WHERE id = 1'), $before + 1, "The change is stored");
        $orm->do('UPDATE people SET age = age - 1 WHERE id = 1');
    };

    # An error handler can read rows before it prints the error in $@.
    subtest earlier_error => sub {
        my %reads = (
            'an equality'     => sub { $people->where({id => 1})->all },
            'a comparison'    => sub { $people->where({id => {'<' => 3}})->all },
            'a list'          => sub { $people->where({id => [1, 2]})->all },
            'sql()'           => sub { $people->where(sql('id < ?', 3))->all },
            'a limit'         => sub { $people->order_by('id')->limit(2)->all },
            'computed fields' => sub { $people->group_by('age')->fields({age => 'age', n => [count => '*']})->all },
            'SQL of its own'  => sub { $orm->handle(\'SELECT id FROM people')->all },
            'count()'         => sub { $people->where({id => {'<' => 3}})->count },
            'one()'           => sub { $people->where({id => {'<' => 3}})->one },
            'iter()'          => sub { $people->iter },
            'update()'        => sub { $people->where({id => 1})->update({name => 'p1'}) },
            'delete()'        => sub { $people->where({id => 99})->delete },
            'the connection'  => sub { $orm->connection->select($people->source, 'SELECT id FROM people', []) },
            'row data'        => sub { $orm->find(people => {id => 1, name => 'p1'}) },
            'a row class'     => sub { $people->row_class('DBIx::QuickORM::Row')->where({id => 1})->one },
        );
        for my $read (sort keys %reads) {
            eval { die "earlier\n" };
            my @got = $reads{$read}->();
            is($@, "earlier\n", "A call with $read leaves an earlier \$\@ alone");
            ok(scalar(@got), "and returns its result");
        }
    };

    # The SQL is built when the rows are read, so an error can come up far from the call that made the mistake.
    subtest error_lines => sub {
        my $limit = $people->limit(-1);
        my $where = $people->where({id => {'bad;' => 1}});
        my $inner = $people->where({id => {-in    => $orm->handle('marks')->fields(['id'])->limit(-1)}});
        my $order = $people->order_by(raw('name'));
        my @cases = (
            [all       => __LINE__, sub { $limit->all }],
            [one       => __LINE__, sub { $limit->one }],
            [only      => __LINE__, sub { $limit->only }],
            [next      => __LINE__, sub { $limit->next }],
            [iter      => __LINE__, sub { $limit->iter }],
            [reset     => __LINE__, sub { $limit->reset }],
            [all       => __LINE__, sub { $inner->all }],
            [all       => __LINE__, sub { $order->all }],
            [count     => __LINE__, sub { $where->count }],
            [update    => __LINE__, sub { $where->update({name => 'x'}) }],
            [update    => __LINE__, sub { $people->update({nmae => 'x'}) }],
            [delete    => __LINE__, sub { $where->delete }],
            [delete    => __LINE__, sub { $where->delete(mark_deleted => 1) }],
            [row_class => __LINE__, sub { my $h = $people->row_class('My::Missing::Row') }],
        );
        my $mistake = join '|' => (
            "^'limit' must be a non-negative integer, got '-1'",
            "Possible SQL injection attempt 'bad;'",
            '^order_by\(\) takes field names and sql\(\), but was given raw\(\)',
            "^The table 'people' has no field 'nmae'",
            "My/Missing/Row.pm",
        );
        for my $case (@cases) {
            my ($method, $line, $code) = @$case;
            my $err = dies { $code->() };
            like($err, qr/$mistake/,                                                      "$method() croaks for line $line");
            like($err, qr/\n    \(from $method\(\) at \Q${\__FILE__}\E line $line\)\n\z/, "and ends with the call that sent the query");
        }

        like(dies { $people->only }, qr/^only\(\) found more than one row at .* called at \Q${\__FILE__}\E line /s, "only() with two rows shows a trace");
    };

    subtest bulk => sub {
        my $five = $people->find(5);
        ok($orm->is_canon(people => $five), "A held row");
        is($people->where({age => {'>=' => 40}})->update({name => 'old'}), 2, "update returns the number of rows changed");
        ok(!$orm->is_canon(people => $five), "and stops holding any row of the table");
        is($dbh->selectcol_arrayref("SELECT id FROM people WHERE name = 'old' ORDER BY id"), [4, 5], "the rows changed");

        my $txn = $orm->txn;
        my $one = $people->find(1);
        is($people->where({name => 'old'})->delete, 2, "delete returns the number of rows deleted");
        is($people->count,                          3, "and they are gone");
        $txn->rollback;
        is($people->count, 5, "a rollback restores them");

        is($people->update({age => 0}), 5, "Without a where every row is updated");
    };

    subtest bulk_delete_mark_deleted => sub {
        my $marks = $orm->handle('marks');
        my $state = sub { DBIx::QuickORM::RowState->state($_[0]) // 'live' };
        my $depth = sub { scalar @{$orm->connection->txns} };
        my $mysql = !$orm->connection->dialect->supports_returning_delete;
        $marks->insert({id => $_, name => "m$_"}) for 1 .. 8;
        my %held = map { $_ => $marks->find($_) } 1 .. 8;

        my @sql;
        my $watch = on_execute { push @sql => $_[0] if $_[0] =~ m/marks/ };
        is($marks->where({id => {'<=' => 2}})->delete(mark_deleted => 1), 2, "mark_deleted returns the number of rows deleted");
        undef $watch;
        is([map { $state->($held{$_}) } 1 .. 3], ['deleted', 'deleted', 'live'], "and marks exactly the deleted rows' held hashes");
        ok(!$orm->is_canon(marks => $held{3}), "the rest of the table is dropped, as by any bulk write");
        is($depth->(), 0, "no transaction is left open");
        if ($mysql) {
            is(scalar(@sql), 2, "$family: two statements");
            like($sql[0], qr/^SELECT .* FOR UPDATE$/, "a SELECT ... FOR UPDATE of the keys");
            like($sql[1], qr/^DELETE /,               "then the DELETE");
            like($sql[1], qr/ IN \(\?, \?\)/,         "by the selected keys, not the same where");
        }
        else {
            is(scalar(@sql), 1, "$family: one statement");
            like($sql[0], qr/^DELETE .* RETURNING ${q}id${q}$/, "DELETE ... RETURNING the key");
        }

        $held{3} = $marks->find(3);    # held again: the first delete dropped the table
        my $txn = $orm->txn;
        is($marks->where({id => 3})->delete(mark_deleted => 1), 1,         "Inside a transaction");
        is($state->($held{3}),                                  'deleted', "the row is marked");
        is($depth->(),                                          1,         "and no extra transaction level is left");
        $txn->rollback;
        is($state->($held{3}),              'live', "a rollback unmarks it");
        is($marks->where({id => 3})->count, 1,      "and the row is back");

        if ($orm->connection->dialect->supports_savepoints) {
            my $outer = $orm->txn;
            my $four  = $marks->find(4);
            my $inner = $orm->txn;
            $marks->where({id => 4})->delete(mark_deleted => 1);
            is($state->($four), 'deleted', "Inside a savepoint the row is marked");
            $inner->rollback;
            is($state->($four), 'live', "rolling the savepoint back unmarks it");
            $outer->commit;
        }

        $held{5} = $marks->find(5);    # each bulk delete drops the table
        $orm->txn(sub { $marks->where({id => 5})->delete(mark_deleted => 1) });
        is($state->($held{5}), 'deleted', "A commit keeps the mark");

        is($marks->where({id => 99})->delete(mark_deleted => 1), 0, "Nothing matching deletes and marks nothing");

        my $seven = $marks->find(7);
        ok($orm->is_canon(marks => $seven), "A held row");
        my $six = $held{6};
        is($marks->where({id => 6})->delete(mark_deleted => 0), 1,      "mark_deleted => 0 is a plain bulk delete");
        is($state->($six),                                      'live', "which marks nothing");
        ok(!$orm->is_canon(marks => $seven), "and drops the table's held rows");

        my $pairs = $orm->handle('pairs');
        my @uuid  = ('0190f0a4-7d6c-7e5b-9c1a-3f2e4d5c6b7a', '0190f0a4-7d6c-7e5b-9c1a-3f2e4d5c6b7b');
        my @pair  = map {
            my $u = $_;
            map { $pairs->insert({u => $u, n => $_}) } 1 .. 2
        } @uuid;
        @sql   = ();
        $watch = on_execute { push @sql => $_[0] if $_[0] =~ m/pairs/ };
        is($pairs->where({n => 1})->delete(mark_deleted => 1), 2, "A compound typed key: the count");
        undef $watch;
        is([map { $state->($_) } @pair], ['deleted', 'live', 'deleted', 'live'], "and exactly the deleted rows are marked");
        is($pairs->count,                2,                                      "the others remain");

        if ($mysql) {
            like($sql[0], qr/^SELECT ${q}u${q}, ${q}n${q} FROM .* FOR UPDATE$/, "$family: the SELECT names every key column");
        }
        else {
            like($sql[0], qr/^DELETE .* RETURNING ${q}u${q}, ${q}n${q}$/, "$family: RETURNING names every key column");
        }

        like(
            dies { $orm->handle('nokey')->delete(mark_deleted => 1) },
            qr/^delete\(mark_deleted => 1\) needs a primary key, and the table 'nokey' has none/,
            "A table without a primary key croaks"
        );
        like(dies { $marks->delete(marked => 1) }, qr/^delete\(\) takes only 'mark_deleted => \$bool'/, "Other arguments croak");
    };

    subtest no_cache => sub {
        my $held = $people->find(2);
        $dbh->do("UPDATE people SET name = 'changed' WHERE id = 2");

        my $row = $people->no_cache->where({id => 2})->only;
        is($row, {id => 2, name => 'changed', age => 0}, "A no_cache read returns the rows as fetched");
        ok(!$orm->is_canon(people => $row),  "which are not current");
        ok($orm->is_canon(people  => $held), "and leaves the held row current");
        is($held->{name}, 'p2', "and unchanged");
        like(dies { $people->update_row($row, {age => 1}) }, qr/is no longer canonical/, "Writing with a no_cache row croaks under enforce_canon");

        my $obj = $people->row_class('DBIx::QuickORM::Row')->no_cache->where({id => 2})->only;
        isa_ok($obj, ['DBIx::QuickORM::Row'], "Row objects work too");
        is($obj->field('name'), 'changed', "over the fetched data");
        ok(!$orm->is_canon(people => $obj), "and are not current either");
        like(dies { $obj->update({age => 1}) }, qr/is no longer canonical/, "so they cannot write");

        like(dies { $people->no_cache(1) }, qr/^no_cache\(\) takes no arguments/,                                 "no_cache takes no argument");
        like(dies { $people->no_cache; 1 }, qr/^no_cache\(\) returns a new handle and leaves this one unchanged/, "and croaks in void context");
        $orm->clear_cache;
    };

    subtest cache => sub {
        $dbh->do("UPDATE people SET name = 'again' WHERE id = 3");

        my $row = $people->no_cache->cache->where({id => 3})->only;
        is($row->{name}, 'again', "cache undoes no_cache: the read is fetched");
        ok($orm->is_canon(people => $row),                  "and ingested, so the row is current");
        ok(lives { $people->update_row($row, {age => 3}) }, "so writing with it passes enforce_canon");

        my $read = $people->cache->where({id => 3})->only;
        ok($orm->is_canon(people => $read), "cache on a handle that never had no_cache changes nothing: rows are ingested");

        like(dies { $people->cache(1) }, qr/^cache\(\) takes no arguments/,                                 "cache takes no argument");
        like(dies { $people->cache; 1 }, qr/^cache\(\) returns a new handle and leaves this one unchanged/, "and croaks in void context");
        $orm->clear_cache;
    };

    subtest data_only_caches => sub {
        my $objects = DBIx::QuickORM->new(dbh => $dbh, omit => {people => ['bio']});
        my $canon   = $objects->handle('people')->data_only(canonical => 1)->where({id => 4})->only;
        is(ref($canon), 'HASH', "data_only gives hashrefs");
        ok($objects->is_canon(people => $canon), "that went through the row cache");
        is($objects->refresh_row(people => {id => 4}, db => 0, data => 1, canonical => 1), exact_ref($canon), "and with canonical => 1 are the cache's own hashes");

        is($objects->handle('people')->data_only(canonical => 1)->where({id => 4})->one, exact_ref($canon), "one reads the same canonical hash");
        my $one = $objects->handle('people')->data_only->where({id => 4})->one;
        is($one, $canon, "and a copy of it with data_only");
        ref_is_not($one, $canon, "not the hash itself");

        my $row = $objects->handle('people')->data_only->where({id => 4})->only;
        ref_is_not($row, $canon, "Without it they are copies");
        is($row, $canon, "holding the same fields");
        ok(!$objects->is_canon(people => $row), "which are not canonical");
        my $was = $canon->{name};
        $row->{name} = 'changed';
        is($canon->{name}, $was, "so changing one leaves the cache alone");
    };

    subtest bare => sub {
        my $objects = DBIx::QuickORM->new(dbh => $dbh, omit => {people => ['bio']});
        my $users   = $objects->handle('people');
        my $held    = $users->find(5);
        my $before  = $held->field('name');
        $dbh->do("UPDATE people SET name = 'bared' WHERE id = 5");

        my $row = $users->bare->where({id => 5})->only;
        is(ref($row),                           'HASH', "bare gives hashrefs, even where row objects are the default");
        is($users->bare->where({id => 5})->one, $row,   "one gives the same hashref data");
        ok(!$objects->is_canon(people => $users->bare->where({id => 5})->one), "also not canonical");
        is([sort keys %$row], [qw/age id name/], "with the default fields");
        is($row->{name},      'bared',           "as fetched");
        ok(!$objects->is_canon(people => $row), "which are not canonical");
        is($held->field('name'), $before, "and leaves the held row unchanged");
        ok($objects->is_canon(people => $held), "and canonical");
        like(dies { $users->update_row($row, {age => 1}) }, qr/is no longer canonical/, "Writing with one croaks under enforce_canon");

        my @some = $users->bare->where({id => {'<=' => 3}})->fields(['name'])->order_by({-desc => 'id'})->all;
        is([map { [sort keys %$_] } @some], [([qw/id name/]) x 3], "It composes with fields");
        is([map { $_->{id} } @some],        [3, 2, 1],             "and order_by");

        my $bare = $users->bare;
        is($bare->row_class, undef, "It sets row_class(undef)");
        isa_ok($bare->row_class('DBIx::QuickORM::Row')->where({id => 5})->only, ['DBIx::QuickORM::Row'], "row_class(\$class) brings back row objects");
        ok($objects->is_canon(people => $bare->cache->data_only(canonical => 1)->where({id => 5})->only), "cache brings back the row cache");

        like(dies { $users->bare(1) }, qr/^bare\(\) takes no arguments/,                                 "bare takes no argument");
        like(dies { $users->bare; 1 }, qr/^bare\(\) returns a new handle and leaves this one unchanged/, "and croaks in void context");
    };

    subtest binary => sub {
        my $bytes = "\x00\xff\xe9 \x01";
        my $blobs = $orm->handle('blobs');
        $blobs->insert({id => 1, data => $bytes});
        $blobs->insert({id => 2, data => "\x01"});
        is($blobs->where({data => $bytes})->only->{id},                   1, "A value compared with a binary field is bound as binary");
        is($blobs->where({data => $bytes})->update({data => "\x02\x00"}), 1, "in bulk writes too");
        is($blobs->where({data => "\x02\x00"})->count,                    1, "and the change is bound as binary");
    };

    subtest find_or_insert => sub {
        my $marks = $orm->handle('marks');
        my $new   = $marks->find_or_insert({id => 71, name => 'foi seven'});
        is($new->{id},                                                              71,                              "A table handle's find_or_insert inserts on its table");
        is($marks->find_or_insert({id => 72, name => 'foi seven'}, by => ['name']), {id => 71, name => 'foi seven'}, "and finds by the 'by' fields");

        my $rows = $marks->row_class('DBIx::QuickORM::Row');
        isa_ok($rows->find_or_insert({id => 71}), ['DBIx::QuickORM::Row'], "with the handle's row class");
        is(ref($rows->data_only->find_or_insert({id => 79, name => 'foi nine'})), 'HASH', "data_only gives the row data");
        is(ref($rows->find_or_insert({id => 79}, data => 1)),                     'HASH', "and so does data => 1");

        like(dies { $marks->where({id => 1})->find_or_insert({id => 80}) },  qr/^find_or_insert\(\) works on the whole table, but the handle has a where/, "It croaks with a where");
        like(dies { $orm->handle(\'SELECT 1')->find_or_insert({id => 80}) }, qr/^find_or_insert\(\) needs a handle on a table, not a query or join/,       "and on a query (or join)");
        is($marks->where({id => 80})->count, 0, "before inserting anything");
    };
};

done_testing;
