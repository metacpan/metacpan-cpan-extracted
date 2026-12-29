# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Dialect::MySQL;
use DBIx::QuickORM::Dialect::SQLite;
use DBIx::QuickORM::Map;
use DBIx::QuickORM::Source::Table;
use DBIx::QuickORM::SQLBuilder;
use DBIx::QuickORM::Value qw/sql/;

my $D   = 'DBIx::QuickORM::Dialect::SQLite';
my $M   = 'DBIx::QuickORM::Dialect::MySQL';
my $map = DBIx::QuickORM::Map->new(tables => {users => {fields => {id => {}, name => {}}, pk => ['id']}});
my $t   = DBIx::QuickORM::Source::Table->new(table => 'users', db_map => $map);

# Supplies no hooks.
package SQLBT::Bare {
    use parent -norequire, 'DBIx::QuickORM::SQLBuilder';
}

# Takes having as literal SQL and order_by as field names, and records each hook call.
package SQLBT::Builder {
    use parent 'DBIx::QuickORM::SQLBuilder';
    our @CALLS;

    sub having_sql {
        my ($self, $dialect, $having, %opts) = @_;
        push @CALLS => [having_sql => $having, \%opts];
        return ("HAVING ($having)", [undef, 'h']);
    }

    sub order_by_sql {
        my ($self, $dialect, $order) = @_;
        push @CALLS => [order_by_sql => $order];
        return ('') unless @$order;
        return ('ORDER BY ' . join(', ' => map { $dialect->quote_identifier($_) } @$order), [undef, 'o']);
    }
}

subtest bare_base => sub {
    my $b = DBIx::QuickORM::SQLBuilder->new;
    ok($b->DOES('DBIx::QuickORM::Role::SQLBuilder'), "The base composes the role");

    is([$b->select($t, $D, fields => ['id'], where => {name => 'x'}, limit => 2)], ['SELECT "id" FROM "users" WHERE ( "name" = ? ) LIMIT 2', [[name => 'x']]], "Without having or order_by the base writes the SELECT");
    is([$b->count($t, $D)],                                                        ['SELECT COUNT(*) AS "count" FROM "users"',               []],              "count");
    is([$b->update($t, $D, {name => 'y'})],                                        ['UPDATE "users" SET "name" = ?',                         [[name => 'y']]], "update");
    is([$b->delete($t, $D, where => {id => 1})],                                   ['DELETE FROM "users" WHERE ( "id" = ? )',                [[id => 1]]],     "delete");
    is($b->combine_where(op => 'and', left => {id => 1}, right => 'id > 0'),       {-and => [{id => 1}, \['( id > 0 )']]}, "combine_where");

    like(dies { $b->select($t, $D, having   => {id => 1}) }, qr/^DBIx::QuickORM::SQLBuilder must implement having_sql\(\) to subclass DBIx::QuickORM::SQLBuilder/,   "having croaks without a subclass");
    like(dies { $b->select($t, $D, order_by => 'id') },      qr/^DBIx::QuickORM::SQLBuilder must implement order_by_sql\(\) to subclass DBIx::QuickORM::SQLBuilder/, "order_by croaks without a subclass");
    like(dies { SQLBT::Bare->new->select($t, $D, order_by => 'id') }, qr/^SQLBT::Bare must implement order_by_sql\(\)/, "The message names the subclass");
};

subtest subclass_hooks => sub {
    my $b = SQLBT::Builder->new;

    local @SQLBT::Builder::CALLS;
    is([$b->select($t, $D, fields => ['id'])], ['SELECT "id" FROM "users"', []], "The hooks are not called without having or order_by");
    is(\@SQLBT::Builder::CALLS,                [],                               "Neither hook is called");

    is(
        [$b->select($t, $D, fields => {n => sql('COUNT(*) + ?', 1)}, where => {id => 1}, group_by => ['name'], having => 'n > 1', order_by => ['name'], limit => 3)],
        ['SELECT COUNT(*) + ? AS "n" FROM "users" WHERE ( "id" = ? ) GROUP BY "name" HAVING (n > 1) ORDER BY "name" LIMIT 3', [[undef, 1], [id => 1], [undef, 'h'], [undef, 'o']]],
        "The clauses follow GROUP BY with a space each, binds in clause order",
    );
    is(
        \@SQLBT::Builder::CALLS,
        [[having_sql => 'n > 1', {arrays_as => 'in', computed => {n => ['(COUNT(*) + ?)', [undef, 1]]}}], [order_by_sql => ['name']]],
        "having_sql gets the computed fields where the dialect takes no alias in HAVING, and the default arrays_as",
    );

    @SQLBT::Builder::CALLS = ();
    $b->select($t, $M, fields => {n => ['COUNT', 'id']}, group_by => ['name'], having => 'n > 1', arrays_as => 'or');
    is(\@SQLBT::Builder::CALLS, [[having_sql => 'n > 1', {arrays_as => 'or', computed => undef}]], "computed is undef where the dialect takes the alias");

    {

        package SQLBT::OrderDialect;
        our @ISA = ('DBIx::QuickORM::Dialect::SQLite');
        our $ORDERED;
        sub limit_sql { $ORDERED = $_[3]; 'LIMIT 1' }
    }
    is([$b->select($t, 'SQLBT::OrderDialect', order_by => [], limit => 1)], ['SELECT * FROM "users" LIMIT 1', []], "An empty clause adds nothing");
    is($SQLBT::OrderDialect::ORDERED,                                       0,                                     "limit_sql() is told an empty order_by means no order");
    $b->select($t, 'SQLBT::OrderDialect', order_by => ['id'], limit => 1);
    is($SQLBT::OrderDialect::ORDERED, 1, "limit_sql() is told the query is ordered when order_by writes a clause");

    like(dies { $b->select($t, $D, arrays_as => 'x') }, qr/^'arrays_as' must be 'in' or 'or', got 'x'/, "arrays_as is checked without a where");
    like(dies { $b->delete($t, $D, arrays_as => 'x') }, qr/^'arrays_as' must be 'in' or 'or', got 'x'/, "delete() checks arrays_as too");
};

done_testing;
