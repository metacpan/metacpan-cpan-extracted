# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Dialect::MySQL;
use DBIx::QuickORM::Dialect::PostgreSQL;
use DBIx::QuickORM::Dialect::SQLite;
use DBIx::QuickORM::Map;
use DBIx::QuickORM::Source::Query;
use DBIx::QuickORM::Source::Table;
use DBIx::QuickORM::SQLBuilder::SQLAbstract;
use DBIx::QuickORM::Value qw/raw inflated binary sql/;

my $D   = 'DBIx::QuickORM::Dialect::SQLite';
my $map = DBIx::QuickORM::Map->new(tables => {users => {fields => {id => {}, name => {}, 'we`ird' => {}}, pk => ['id']}});
my $t   = DBIx::QuickORM::Source::Table->new(table => 'users',                             db_map => $map);
my $q   = DBIx::QuickORM::Source::Query->new(sql   => 'SELECT id FROM users WHERE id > ?', binds  => [5]);
my $b   = DBIx::QuickORM::SQLBuilder::SQLAbstract->new;

ok($b->DOES('DBIx::QuickORM::Role::SQLBuilder'), "The builder composes the role");

subtest select => sub {
    is([$b->select($t, $D)], ['SELECT * FROM `users`', []], "Without fields every column is selected");
    is(
        [$b->select($t, $D, fields => ['id', 'we`ird'], where => {name => 'bob', id => {'>' => 3}}, order_by => [{-desc => 'name'}, 'id'])],
        ['SELECT `id`, `we``ird` FROM `users` WHERE ( ( `id` > ? AND `name` = ? ) ) ORDER BY `name` DESC, `id`', [[id => 3], [name => 'bob']]],
        "Fields are quoted through the dialect; where and order use SQL::Abstract with column binds",
    );
    is([$b->select($t, $D, where => {name => undef})],              ['SELECT * FROM `users` WHERE ( `name` IS NULL )', []],              "undef is IS NULL");
    is([$b->select($t, $D, where => \['name = ?', [name => 'x']])], ['SELECT * FROM `users` WHERE ( name = ? )',       [[name => 'x']]], "Literal SQL binds are pairs");

    is(
        [$b->select($t, $D, order_by => [{-desc => sql('name = ?', 'bob')}, sql('LOWER(name)'), 'id'])],
        ['SELECT * FROM `users` ORDER BY name = ? DESC, LOWER(name), `id`', [[undef, 'bob']]],
        "An order takes sql() markers, alone or under a direction, with their binds",
    );
    is([$b->select($t, $D, order_by => \'LOWER(name)')], ['SELECT * FROM `users` ORDER BY LOWER(name)', []], "and a reference to a string of SQL");
    for my $order (raw('name'), [id => binary('name')], {-desc => inflated('name')}, [{-asc => ['id', raw('name')]}]) {
        like(dies { $b->select($t, $D, order_by => $order) }, qr/^order_by\(\) takes field names and sql\(\), but was given (?:raw|binary|inflated)\(\) at/, "but no other marker, which would sort nothing");
    }

    is([$b->select($t, $D, limit => 10)],              ['SELECT * FROM `users` LIMIT 10',                           []], "limit");
    is([$b->select($t, $D, limit => 10, offset => 5)], ['SELECT * FROM `users` LIMIT 10 OFFSET 5',                  []], "limit and offset");
    is([$b->select($t, $D, offset => 5)],              ['SELECT * FROM `users` LIMIT 9223372036854775807 OFFSET 5', []], "an offset alone gets the largest limit");

    like(dies { $b->select($t, $D, limit    => -1) },        qr/^'limit' must be a non-negative integer, got '-1'/,                                                                                                         "A negative limit croaks");
    like(dies { $b->select($t, $D, offset   => 'x') },       qr/^'offset' must be a non-negative integer, got 'x'/,                                                                                                         "and a non-number offset");
    like(dies { $b->select($t, $D, limit    => "\x{663}") }, qr/^'limit' must be a non-negative integer/,                                                                                                                   "and a non-ASCII digit");
    like(dies { $b->select($t, $D, distinct => 1) },         qr/^Unknown request key\(s\) for select\(\): distinct\. The keys are: arrays_as, fields, group_by, having, limit, offset, order_by, where, where_builders at/, "Unknown request keys croak");

    is([$b->select($q, $D)], ['SELECT id FROM users WHERE id > ?', [[undef, 5]]], "A query source with nothing added runs as written");
    is(
        [$b->select($q, $D, where => {id => 7}, limit => 1)],
        ["SELECT * FROM (SELECT id FROM users WHERE id > ?\n) qorm_query WHERE ( `id` = ? ) LIMIT 1", [[undef, 5], [id => 7]]],
        "and is a subquery when something is added, its binds first",
    );

    is([$b->select($t, 'DBIx::QuickORM::Dialect::PostgreSQL', fields => ['id'], where => {name => 'x'})], ['SELECT "id" FROM "users" WHERE ( "name" = ? )', [[name => 'x']]], "Quoting follows the dialect: double quotes on PostgreSQL");
    is([$b->select($t, 'DBIx::QuickORM::Dialect::MySQL',      fields => ['id'], where => {name => 'x'})], ['SELECT `id` FROM `users` WHERE ( `name` = ? )', [[name => 'x']]], "and backticks on MySQL");
};

subtest aggregate => sub {
    is(
        [$b->select($t, $D, fields => {n => sql('COUNT(*) + ?', 1), name => 'name'}, where => {id => {'>' => 1}}, group_by => ['name'], having => sql('COUNT(*) > ?', 2), order_by => {-desc => 'n'}, limit => 3)],
        ['SELECT COUNT(*) + ? AS `n`, `name` AS `name` FROM `users` WHERE ( `id` > ? ) GROUP BY `name` HAVING ( COUNT(*) > ? ) ORDER BY `n` DESC LIMIT 3', [[undef, 1], [id => 1], [undef, 2]]],
        "Computed fields, then WHERE, GROUP BY, HAVING, ORDER BY, binds in that order",
    );
    my %agg = (fields => {n => sql('COUNT(*) + ?', 1), name => 'name'}, group_by => ['name'], having => {-or => [{n => {'>' => 2}}, {name => 'x'}]});
    is(
        [$b->select($t, $D, %agg)],
        ['SELECT COUNT(*) + ? AS `n`, `name` AS `name` FROM `users` GROUP BY `name` HAVING ( ( (COUNT(*) + ?) > ? OR `name` = ? ) )', [[undef, 1], [undef, 1], [n => 2], [name => 'x']]],
        "having naming a computed column gets its SQL and binds where the dialect takes no alias there",
    );
    is(
        [$b->select($t, 'DBIx::QuickORM::Dialect::MySQL', %agg)],
        ['SELECT COUNT(*) + ? AS `n`, `name` AS `name` FROM `users` GROUP BY `name` HAVING ( ( `n` > ? OR `name` = ? ) )', [[undef, 1], [n => 2], [name => 'x']]],
        "and keeps the name where it does",
    );
    is(
        [$b->select($t, $D, fields => {flag => sql('COUNT(*) > 1 OR MAX(id) = 0')}, group_by => ['name'], having => {flag => 1})]->[0],
        'SELECT COUNT(*) > 1 OR MAX(id) = 0 AS `flag` FROM `users` GROUP BY `name` HAVING ( (COUNT(*) > 1 OR MAX(id) = 0) = ? )',
        "the column's SQL is parenthesized, so a low-precedence operator keeps its meaning",
    );

    my $facts = DBIx::QuickORM::Map->new(tables => {posts => {fields => {id => {type => 'integer', affinity => 'numeric'}, title => {affinity => 'string'}}}});
    my $posts = DBIx::QuickORM::Source::Table->new(table => 'posts', db_map => $facts);
    my %num   = (fields => {n => ['count', '*'], top => ['MAX', 'id'], last => ['MAX', 'title']}, group_by => ['title'], having => {n => 1, top => 2, last => 'x'});
    is(
        [$b->select($posts, $D, %num)]->[0],
        'SELECT MAX(`title`) AS `last`, count(*) AS `n`, MAX(`id`) AS `top` FROM `posts` GROUP BY `title` HAVING ( ( MAX(`title`) = ? AND CAST(count(*) AS NUMERIC) = ? AND CAST(MAX(`id`) AS NUMERIC) = ? ) )',
        "SQLite gets a cast around an aggregate that is a number",
    );
    like([$b->select($posts, 'DBIx::QuickORM::Dialect', %num)]->[0], qr/HAVING \( \( MAX\("title"\) = \? AND count\(\*\) = \? AND MAX\("id"\) = \? \) \)\z/, "other databases get the aggregate alone");
    is([$b->select($t, $D, fields => {k => 'u.name'}, group_by => ['u.name'], having => {'u.name' => 'x'})], ['SELECT `u`.`name` AS `k` FROM `users` GROUP BY `u`.`name` HAVING ( `u`.`name` = ? )', [['u.name' => 'x']]], "Qualified names are quoted in parts");
    is([$b->select($t, $D, fields => ['users.name', 'id'])],                                                 ['SELECT `users`.`name`, `id` FROM `users`',                                            []],                  "in a plain field list too");
    is([$b->select($t, $D, fields => {top => ['MAX', 'u.we`ird']})],                                         ['SELECT MAX(`u`.`we``ird`) AS `top` FROM `users`',                                     []],                  "[FUNC, field] renders FUNC(field) with the field quoted");
    is([$b->select($t, $D, fields => {n => ['COUNT', '*']})],                                                ['SELECT COUNT(*) AS `n` FROM `users`',                                                 []],                  "and FUNC(*) for the field '*', unquoted");
};

subtest where_builders => sub {
    my @chain = map { "DBIx::QuickORM::WhereBuilder::$_" } qw/RawSQL Simple SQLAbstract/;
    require "DBIx/QuickORM/WhereBuilder/$_.pm" for qw/RawSQL Simple/;

    is([$b->select($t, $D, where => 'id > 1', where_builders => \@chain)],                 ['SELECT * FROM `users` WHERE ( id > 1 )',                       []],                         "A string is raw SQL");
    is([$b->select($t, $D, where => {name => 'x'}, where_builders => \@chain)],            ['SELECT * FROM `users` WHERE ( `name` = ? )',                   [[name => 'x']]],            "A plain hash goes to Simple");
    is([$b->select($t, $D, where => {id => {'>' => 1}}, where_builders => \@chain)],       ['SELECT * FROM `users` WHERE ( `id` > ? )',                     [[id => 1]]],                "Anything else to SQLAbstract");
    is([$b->select($t, $D, where => {}, where_builders => \@chain)],                       ['SELECT * FROM `users`',                                        []],                         "An empty where is no WHERE");
    is([$b->count($t, $D, where => {name => 'x'}, where_builders => \@chain)],             ['SELECT COUNT(*) AS `count` FROM `users` WHERE ( `name` = ? )', [[name => 'x']]],            "count takes the chain");
    is([$b->delete($t, $D, where => 'id = 2', where_builders => \@chain)],                 ['DELETE FROM `users` WHERE ( id = 2 )',                         []],                         "delete too");
    is([$b->update($t, $D, {name => 'y'}, where => {id => 2}, where_builders => \@chain)], ['UPDATE `users` SET `name` = ? WHERE ( `id` = ? )',             [[name => 'y'], [id => 2]]], "and update");
    is(
        [$b->select($t, $D, fields => ['name'], where => 'id > 1', where_builders => [$chain[0]], group_by => ['name'], having => {name => 'x'})],
        ['SELECT `name` FROM `users` WHERE ( id > 1 ) GROUP BY `name` HAVING ( `name` = ? )', [[name => 'x']]],
        "having is not rendered through the chain, which here takes only raw SQL",
    );
    like(dies { $b->select($t, $D, where => 'id > 1', where_builders => [$chain[1]]) }, qr/^No where builder can build this where: id > 1/, "A where no builder takes croaks");
};

subtest repeated_shapes => sub {
    my $fresh = DBIx::QuickORM::SQLBuilder::SQLAbstract->new;
    my @list  = ('id', 'we`ird');

    is([$fresh->select($t, $D, fields => \@list, where => {id => 1})],             ['SELECT `id`, `we``ird` FROM `users` WHERE ( `id` = ? )',         [[id => 1]]],            "A field list is quoted");
    is([$fresh->select($t, $D, fields => \@list, where => {id => 2})],             ['SELECT `id`, `we``ird` FROM `users` WHERE ( `id` = ? )',         [[id => 2]]],            "and the same list again binds the new value");
    is([$fresh->select($t, $D, fields => \@list, where => {id => undef})],         ['SELECT `id`, `we``ird` FROM `users` WHERE ( `id` IS NULL )',     []],                     "an undef value still becomes IS NULL");
    is([$fresh->select($t, $D, fields => \@list, where => {id => [1, 2]})],        ['SELECT `id`, `we``ird` FROM `users` WHERE ( `id` IN ( ?, ? ) )', [[id => 1], [id => 2]]], "an arrayref still becomes an IN list");
    is([$fresh->select($t, $D, fields => \@list, where => {id => sql('> ?', 3)})], ['SELECT `id`, `we``ird` FROM `users` WHERE ( `id` > ? )',         [[undef, 3]]],           "and sql() is still used as literal SQL");

    is([$fresh->select($t, $D,                                    fields => ['id'])],       ['SELECT `id` FROM `users`',            []], "Another list gets its own SQL");
    is([$fresh->select($t, $D,                                    fields => ['id.name'])],  ['SELECT `id`.`name` FROM `users`',     []], "and a qualified name does not reuse the SQL for its parts");
    is([$fresh->select($t, 'DBIx::QuickORM::Dialect::PostgreSQL', fields => \@list)],       ['SELECT "id", "we`ird" FROM "users"',  []], "The same list under another dialect is quoted for that dialect");
    is([$fresh->select($t, 'DBIx::QuickORM::Dialect::MySQL',      fields => \@list)],       ['SELECT `id`, `we``ird` FROM `users`', []], "MySQL too");
    is([$fresh->select($t, $D,                                    fields => {id => 'id'})], ['SELECT `id` AS `id` FROM `users`',    []], "Computed fields with the same names do not reuse the list's SQL");

    push @list => 'name';
    is([$fresh->select($t, $D, fields => \@list)], ['SELECT `id`, `we``ird`, `name` FROM `users`', []], "After a list changes in place, the SQL matches its new contents");
    pop @list;

    # A join sends a hashref of names under labels.
    my $marker = sql('name || ?', 'x');
    is([$fresh->select($t, $D, fields => {a => 'id',   b => 'name'})], ['SELECT `id` AS `a`, `name` AS `b` FROM `users`', []], "Names under labels ($_)") for 1, 2;
    is([$fresh->select($t, $D, fields => {a => 'name', b => 'id'})],   ['SELECT `name` AS `a`, `id` AS `b` FROM `users`', []], "Other names under the same labels get their own SQL");
    is([$fresh->select($t, $D, fields => ['a', 'id', 'b', 'name'])],  ['SELECT `a`, `id`, `b`, `name` FROM `users`', []], "and so does an arrayref of the same strings");
    is([$fresh->select($t, $D, fields => {a => 'id', b => $marker})], ['SELECT `id` AS `a`, name || ? AS `b` FROM `users`', [[undef, 'x']]], "A list with sql() is written each time, with its binds ($_)") for 1, 2;

    is([$fresh->select($t, $D, fields => \@list, limit => 1)],                   ['SELECT `id`, `we``ird` FROM `users` LIMIT 1',          []], "The limit is added on each call");
    is([$fresh->select($t, $D, fields => \@list, limit => 2, offset => 4)],      ['SELECT `id`, `we``ird` FROM `users` LIMIT 2 OFFSET 4', []], "with the offset");
    is([$fresh->select($t, $D, fields => \@list, order_by => 'id')],             ['SELECT `id`, `we``ird` FROM `users` ORDER BY `id`',    []], "An order is still added");
    is([$fresh->select($t, $D, fields => \@list, having => {}, order_by => [])], ['SELECT `id`, `we``ird` FROM `users`',                  []], "With an empty having or order, no clause is added");
    {

        package SQLAT::OrderDialect;
        our @ISA = ('DBIx::QuickORM::Dialect::SQLite');
        our $ORDERED;
        sub limit_sql { $ORDERED = $_[3]; 'LIMIT 1' }
    }
    $fresh->select($t, 'SQLAT::OrderDialect', order_by => [], limit => 1);
    is($SQLAT::OrderDialect::ORDERED, 0, "An empty order tells limit_sql() the query is not ordered");
    $fresh->select($t, 'SQLAT::OrderDialect', order_by => 'id', limit => 1);
    is($SQLAT::OrderDialect::ORDERED, 1, "and an order tells it the query is");
};

subtest count => sub {
    is([$b->count($t, $D)], ['SELECT COUNT(*) AS `count` FROM `users`', []], "count");
    is([$b->count($t, $D, where => {id => 1})], ['SELECT COUNT(*) AS `count` FROM `users` WHERE ( `id` = ? )', [[id => 1]]], "with a where");
    like(dies { $b->count($t, $D, limit => 1) }, qr/^Unknown request key\(s\) for count\(\): limit/, "count takes only a where");
};

subtest update => sub {
    is(
        [$b->update($t, $D, {name => 'x', id => 2}, where => {name => 'y'})],
        ['UPDATE `users` SET `id` = ?, `name` = ? WHERE ( `name` = ? )', [[id => 2], [name => 'x'], [name => 'y']]],
        "update sets each field, then the where",
    );
    is([$b->update($t, $D, {name => 'x'})], ['UPDATE `users` SET `name` = ?', [[name => 'x']]], "Without a where every row");
    like(dies { $b->update($t, $D, {}) }, qr/^update\(\) needs a hashref of at least one value/, "No values croaks");
};

subtest delete => sub {
    is([$b->delete($t, $D, where => {id => [1, 2]})], ['DELETE FROM `users` WHERE ( `id` IN ( ?, ? ) )', [[id => 1], [id => 2]]], "delete");
    is([$b->delete($t, $D)], ['DELETE FROM `users`', []], "Without a where every row");
};

subtest combine_where => sub {
    is($b->combine_where(op => 'and', left => {id => 1}, right => {name => 'x'}), {-and => [{id => 1}, {name => 'x'}]}, "and nests both sides under -and");
    is($b->combine_where(op => 'or',  left => {id => 1}, right => {name => 'x'}), {-or  => [{id => 1}, {name => 'x'}]}, "or under -or");
    is($b->combine_where(op => 'and', left => {},        right => {name => 'x'}), {name => 'x'},                        "An empty side drops out of and");
    is($b->combine_where(op => 'and', left => {id => 1}, right => []),            {id   => 1},                          "either side");
    is($b->combine_where(op => 'or', left => undef, right => {name => 'x'}), {}, "and makes or match every row");
    my $r = raw(1);
    is(
        [$b->select($t, $D, where => $b->combine_where(op => 'or', left => {id => $r}, right => {name => sql('= lower(?)', 'X')}))],
        ['SELECT * FROM `users` WHERE ( ( `id` = ? OR `name` = lower(?) ) )', [[id => exact_ref($r)], [undef, 'X']]],
        "Markers on either side still work",
    );
    is($b->combine_where(op => 'and', left => 'id > 1', right => {name => 'x'}), {-and => [\['( id > 1 )'], {name => 'x'}]}, "A plain-string side becomes literal SQL in parentheses");
    is($b->combine_where(op => 'or', left => {id => 1}, right => 'id > 1'), {-or => [{id => 1}, \['( id > 1 )']]}, "on either side");
    is(
        [$b->select($t, $D, where => $b->combine_where(op => 'or', left => 'id > 1', right => 'id < 0'))],
        ['SELECT * FROM `users` WHERE ( ( ( id > 1 ) OR ( id < 0 ) ) )', []],
        "and renders as raw SQL, even as both sides",
    );
    is(
        [$b->select($t, $D, where => $b->combine_where(op => 'and', left => 'id = 1 OR id = 2', right => {name => 'x'}))],
        ['SELECT * FROM `users` WHERE ( ( ( id = 1 OR id = 2 ) AND `name` = ? ) )', [[name => 'x']]],
        "The parentheses keep an OR in a raw side grouped",
    );
    is(
        [$b->select($t, $D, where => $b->combine_where(op => 'and', left => sql('id = ? OR id = ?', 1, 2), right => {name => 'x'}))],
        ['SELECT * FROM `users` WHERE ( ( ( id = ? OR id = ? ) AND `name` = ? ) )', [[undef, 1], [undef, 2], [name => 'x']]],
        "and in an sql marker side",
    );
    my $m = $b->combine_where(op => 'and', left => sql('id = ? OR id = ?', 1, 2), right => {name => 'x'})->{-and}->[0];
    is([$m->kind, $m->value, $m->binds], ['sql', '( id = ? OR id = ? )', [1, 2]], "An sql marker side becomes a new marker in parentheses, keeping its binds");
    is(
        $b->combine_where(op => 'or', left => \['id = ? OR id = ?', [id => 1], [id => 2]], right => {name => 'x'}),
        {-or => [\['( id = ? OR id = ? )', [id => 1], [id => 2]], {name => 'x'}]},
        "A \\[...] side is wrapped too, keeping its binds",
    );
    my $s_under = sql('= ?', 'x');
    my $h       = {name => $s_under, -and => [$s_under]};
    is($b->combine_where(op => 'and', left => $h, right => {id => 1}),     {-and => [exact_ref($h), {id => 1}]}, "A hash side is never recursed into, even with markers inside");
    is($b->combine_where(op => 'and', left => '', right => {name => 'x'}), {name => 'x'},                        "An empty string is an empty side");
    is($b->combine_where(op => 'or', left => {id => 1}, right => ''),      {},                                   "under or too");
    is([$b->select($t, $D, where => '')],                                  ['SELECT * FROM `users`', []],        "An empty-string where renders as none");
    like(dies { $b->combine_where(op => 'xor', left => {}, right => {}) }, qr/^combine_where\(\) takes op 'and' or 'or'/, "Any other op croaks");
    like(dies { $b->combine_where(op => 'and', bogus => 1) }, qr/^Unknown request key\(s\) for combine_where\(\): bogus\. The keys are: left, op, right at/, "and so do unknown keys");
};

subtest markers => sub {
    my ($r, $i, $bin) = (raw('r'), inflated('i'), binary('b'));
    is(
        [$b->select($t, $D, where => {name => $r, id => {-in => [$i, 3]}, -or => [{id => $bin}, {name => {'!=' => $r}}]})],
        [
            'SELECT * FROM `users` WHERE ( ( ( `id` = ? OR `name` != ? ) AND `id` IN ( ?, ? ) AND `name` = ? ) )',
            [[id => exact_ref($bin)], [name => exact_ref($r)], [id => exact_ref($i)], [id => 3], [name => exact_ref($r)]],
        ],
        "raw, inflated, and binary markers become binds of the field they are under",
    );
    is(
        [$b->select($t, $D, where => {name => sql('= lower(?)', 'X'), id => {'>' => sql('? + 1', 2)}, -and => [sql('1 = ?', 1)]})],
        ['SELECT * FROM `users` WHERE ( ( 1 = ? AND `id` > ? + 1 AND `name` = lower(?) ) )', [[undef, 1], [undef, 2], [undef, 'X']]],
        "sql markers are literal SQL wherever they are: under a field it supplies its own operator",
    );
    is([$b->select($t, $D, where => {name => {'=' => sql('lower(?)', 'X')}})],    ['SELECT * FROM `users` WHERE ( `name` = lower(?) )',          [[undef, 'X']]],            "or follows one");
    is([$b->select($t, $D, where => {id => {-between => sql('? AND ?', 1, 3)}})], ['SELECT * FROM `users` WHERE ( ( `id` BETWEEN ? AND ? ) )',   [[undef, 1], [undef, 3]]],  "or an operator taking SQL as it is");
    is([$b->select($t, $D, where => [name => sql('= ?', 'a'), id => 1])],         ['SELECT * FROM `users` WHERE ( ( `name` = ? OR `id` = ? ) )', [[undef, 'a'], [id => 1]]], "in an array of pairs too");
    is(
        [$b->update($t, $D, {name => sql('upper(?)', 'x'), id => $bin}, where => {id => 1})],
        ['UPDATE `users` SET `id` = ?, `name` = upper(?) WHERE ( `id` = ? )', [[id => exact_ref($bin)], [undef, 'x'], [id => 1]]],
        "an sql marker as an update value is written into the SQL",
    );
};

subtest helpers => sub {
    ok($b->sqla($D)->isa('SQL::Abstract'), "sqla is an SQL::Abstract");
    ref_is($b->sqla($D), $b->sqla($D), "made once per quote character");
    ref_is_not($b->sqla($D), $b->sqla('DBIx::QuickORM::Dialect::PostgreSQL'), "one per quote character");

    my ($r, $s) = (raw('r'), sql('= ?', 1));
    is($b->convert_where({a => $r, b => [$s], c => 1}), {a => {-value => exact_ref($r)}, b => [\['= ?', [undef, 1]]], c => 1}, "convert_where rewrites markers at any depth");
    is($b->convert_where([a => $s, $s]),                [a => \['= ?', [undef, 1]], \['= ?', [undef, 1]]],                     "convert_where does not look at position: every sql marker is left bare");

    is($b->convert_where({a => raw(undef), b => {'!=' => inflated(undef)}, c => binary(undef)}), {a => undef, b => {'!=' => undef}, c => undef}, "a marker holding undef becomes a plain undef");

    is($b->convert_where({a => ['-or'], b => {'!=' => ['-AND']}}),                         {a => ['-or', '-or'], b => {'!=' => ['-AND', '-AND']}},          "a list of only -or or -and is a list of one value");
    is($b->convert_where([a => ['-and']]),                                                 [a => ['-and', '-and']],                                         "in a list of pairs too");
    is($b->convert_where({a => {-value => ['-or']}}),                                      {a => {-value => ['-or']}},                                      "a list under -value is one value and stays as it is");
    is($b->convert_where({a => [-and => 1, 2], b => ['x', '-or'], c => [undef], d => []}), {a => [-and => 1, 2], b => ['x', '-or'], c => [undef], d => []}, "other lists stay as they are");

    is(
        $b->convert_where({a => \1, b => \0, -or => [{c => \1}, {d => {'>' => \'1'}}], e => \'2', f => [\1]}),
        {a => 1, b => 0, -or => [{c => 1}, {d => {'>' => \'1'}}], e => \'2', f => [\1]},
        "A field's \\1 or \\0 becomes 1 or 0, under -or too, while other literal SQL and anything under an operator or in a list is kept",
    );
};

# Test origin: AI
subtest arrays_as => sub {
    is([$b->select($t, $D, where => {id => [1, 2]})],                                   ['SELECT * FROM `users` WHERE ( `id` IN ( ?, ? ) )',                           [[id => 1], [id => 2]]],                "An arrayref of values is IN by default");
    is([$b->select($t, $D, where => {id => [1, 2]}, arrays_as => 'in')],                ['SELECT * FROM `users` WHERE ( `id` IN ( ?, ? ) )',                           [[id => 1], [id => 2]]],                "and with arrays_as 'in'");
    is([$b->select($t, $D, where => {id => [1, 2]}, arrays_as => 'or')],                ['SELECT * FROM `users` WHERE ( ( `id` = ? OR `id` = ? ) )',                   [[id => 1], [id => 2]]],                "an OR chain with 'or'");
    is([$b->count($t, $D, where => {id => [1, 2]}, arrays_as => 'or')],                 ['SELECT COUNT(*) AS `count` FROM `users` WHERE ( ( `id` = ? OR `id` = ? ) )', [[id => 1], [id => 2]]],                "count takes it");
    is([$b->update($t, $D, {name => 'x'}, where => {id => [1, 2]}, arrays_as => 'or')], ['UPDATE `users` SET `name` = ? WHERE ( ( `id` = ? OR `id` = ? ) )',           [[name => 'x'], [id => 1], [id => 2]]], "update takes it");
    is([$b->delete($t, $D, where => {id => [1, 2]}, arrays_as => 'or')],                ['DELETE FROM `users` WHERE ( ( `id` = ? OR `id` = ? ) )',                     [[id => 1], [id => 2]]],                "delete takes it");
    is([$b->select($t, $D, where => {id => [1]})],                                      ['SELECT * FROM `users` WHERE ( `id` = ? )',                                   [[id => 1]]],                           "One value is an equality");
    is(
        [$b->select($t, $D, where => {id => [{'>' => 5}, 1]})],
        ['SELECT * FROM `users` WHERE ( ( `id` > ? OR `id` = ? ) )', [[id => 5], [id => 1]]],
        "An array holding a hashref stays an OR chain",
    );
    is(
        [$b->select($t, $D, fields => {n => ['count', 'id']}, group_by => ['name'], having => {name => ['a', 'b']}, arrays_as => 'or')],
        ['SELECT count(`id`) AS `n` FROM `users` GROUP BY `name` HAVING ( ( `name` = ? OR `name` = ? ) )', [[name => 'a'], [name => 'b']]],
        "having takes it",
    );

    ref_is($b->sqla($D), $b->sqla($D, arrays_as => 'in'), "The default is 'in'");
    ref_is_not($b->sqla($D), $b->sqla($D, arrays_as => 'or'), "Each setting has its own SQL::Abstract");
    like(dies { $b->sqla($D, arrays_as => 'and') },                         qr/^'arrays_as' must be 'in' or 'or', got 'and'/, "Any other setting croaks");
    like(dies { $b->select($t, $D, where => {id => 1}, arrays_as => 'x') }, qr/^'arrays_as' must be 'in' or 'or', got 'x'/,   "through a request too");
};

# Test origin: AI
# The builder writes the most common conditions and orders without SQL::Abstract, and the SQL must be the same.
subtest plain_forms => sub {
    my $asked = 0;
    my $mock  = mock 'SQL::Abstract' => (before => [where => sub { $asked++ }]);
    my $by    = sub { my $code = pop; $asked = 0; my @got = $code->(); [$asked ? 'SQL::Abstract' : 'the builder', @got] };
    my @names = map { "DBIx::QuickORM::Dialect::$_" } qw/PostgreSQL MySQL SQLite/;

    my $where_as = sub {
        my ($dialect, $as, $where, $who, $what) = @_;
        my ($sql, @binds) = $b->sqla($dialect, arrays_as => $as)->where($where);
        my $got = $by->(sub { DBIx::QuickORM::WhereBuilder::SQLAbstract->build_where($where, $t, $dialect, arrays_as => $as) });
        is($got, [$who, $sql =~ s/^ WHERE //r, \@binds], "$dialect, '$as': $what");
    };

    my @plain  = (1, 0, '', 'bob', undef, {'=' => 1}, {'!=' => 'x'}, {'<>' => ''}, {'<' => 0}, {'<=' => 2}, {'>' => 3}, {'>=' => 4});
    my @lists  = ([], [7], [1, 'b', 3]);
    my @other  = ({'!=' => undef}, {'>' => 1, '<' => 5}, {-in => [1, 2]}, {LIKE => 'b%'}, {'>' => [1, 2]}, [1, undef], ['-or', 1], [{'>' => 5}, 1], \'= 1', {'=' => \'now()'});
    my @joined = (
        {-and => [{id => 1},                            {name => 'x'}]},
        {-and => [{id => {'>' => 1}},                   {id => {'<' => 5}}]},
        {-and => [{id => 1, name => undef},             {'users.id' => [1, 2]}]},
        {-and => [{-and => [{id => 1}, {name => 'x'}]}, {id => [4], name => 'y'}]},
    );
    my @nested = (
        {'a b' => 1},
        [{id => 1}, {name => 'x'}],
        {-or  => [{id => 1}, {name => 'x'}]},
        {-and => [{id => 1}, {-or => [{id => 1}, {name => 'x'}]}]},
        {-and => [{id => 1}, \['name = ?', [name => 'x']]]},
        {-and => [id => 1]},
        {-and => [{id => 1}], name => 'x'},
    );
    for my $dialect (@names) {
        for my $as (qw/in or/) {
            $where_as->($dialect, $as, {id => $plain[$_]}, 'the builder', "a plain value ($_)") for 0 .. $#plain;
            $where_as->($dialect, $as, {id => $plain[$_], 'users.name' => $plain[$_ - 1]}, 'the builder',                                 "two plain values ($_)") for 0 .. $#plain;
            $where_as->($dialect, $as, {id => $lists[$_], name         => 'x'},            $as eq 'in' ? 'the builder' : 'SQL::Abstract', "a list ($_)")           for 0 .. $#lists;
            $where_as->($dialect, $as, {id => $other[$_], name         => 'x'},            'SQL::Abstract',                               "another value ($_)")    for 0 .. $#other;
        }
        $where_as->($dialect, 'in', $joined[$_], 'the builder',   "conditions joined by and() ($_)") for 0 .. $#joined;
        $where_as->($dialect, 'in', $nested[$_], 'SQL::Abstract', "another form ($_)")               for 0 .. $#nested;
    }

    my @orders = ('id', 'users.id', ['id', 'name'], {-asc => 'id'}, {-desc => 'users.id'}, [{-desc => 'id'}, 'name', {-asc => 'x9'}]);
    my @raw    = ('id DESC', \'RANDOM()', {-desc => ['id', 'name']}, ['id', \'RANDOM()'], [], 0);
    for my $dialect (@names) {
        for my $case ((map { ['the builder', $_] } @orders), map { ['SQL::Abstract', $_] } @raw) {
            my ($who, $order) = @$case;
            my ($sql) = $b->sqla($dialect)->where(undef, $order);
            is($by->(sub { $b->order_by_sql($dialect, $order) }), [$who, $sql =~ s/^ //r], "$dialect: the order '$sql'");
        }
        ok(dies { $b->order_by_sql($dialect, {'' => 'id'}) }, "$dialect: an order hash with an empty key croaks");
    }
};

# Test origin: AI
# A subclass can have its own SQL::Abstract object, or change an order before it is written.
subtest own_methods => sub {
    {

        package My::Builder::Sqla;
        use parent -norequire, 'DBIx::QuickORM::SQLBuilder::SQLAbstract';
        sub sqla { SQL::Abstract->new(case => 'lower') }

        package My::Builder::Convert;
        use parent -norequire, 'DBIx::QuickORM::SQLBuilder::SQLAbstract';
        sub convert_where { \'name DESC' }
    }

    is([My::Builder::Sqla->new->order_by_sql($D, 'name')],    ['order by name'],      "A subclass with its own sqla() writes a plain order with it");
    is([My::Builder::Convert->new->order_by_sql($D, 'name')], ['ORDER BY name DESC'], "and a subclass with its own convert_where() gets a plain order");
};

# Test origin: AI
subtest injection_guard => sub {
    like(dies { $b->select($t, $D, where => {id    => {'; DROP TABLE users' => 1}}) }, qr/Possible SQL injection attempt/, "An operator holding ';' croaks");
    like(dies { $b->select($t, $D, where => {'-x;' => 1}) },                           qr/Possible SQL injection attempt/, "and so does a '-' key holding one");
    like(dies { $b->select($t, $D, where => {id => {'; x' => 1}}, arrays_as => 'or') }, qr/Possible SQL injection attempt/, "with either arrays_as setting");
};

done_testing;
