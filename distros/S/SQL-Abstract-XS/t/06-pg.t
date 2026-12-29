# The tests of SQL::Abstract::Pg, with the exact SQL
use strict;
use warnings;
use utf8;

use Test::More;
use SQL::Abstract::XS;

my $abstract = SQL::Abstract::XS->new(array_datatypes => 1, name_sep => '.', quote_char => '"');

subtest 'Basics' => sub {
  is_deeply [$abstract->insert('foo', {bar => 'baz'})], ['INSERT INTO "foo" ("bar") VALUES (?)', 'baz'], 'right query';
  is_deeply [$abstract->select('foo', '*')],            ['SELECT * FROM "foo"'],                         'right query';
  is_deeply [$abstract->select(['foo', 'bar', 'baz'])], ['SELECT * FROM "foo", "bar", "baz"'],           'right query';
};

subtest 'ON CONFLICT' => sub {
  my @sql = $abstract->insert('foo', {bar => 'baz'}, {on_conflict => \'do nothing'});
  is_deeply \@sql, ['INSERT INTO "foo" ("bar") VALUES (?)  ON CONFLICT do nothing', 'baz'], 'right query';
  @sql = $abstract->insert('foo', {bar => 'baz'}, {on_conflict => undef});
  is_deeply \@sql, ['INSERT INTO "foo" ("bar") VALUES (?)  ON CONFLICT DO NOTHING', 'baz'], 'right query';
  @sql = $abstract->insert('foo', {bar => 'baz'}, {on_conflict => \'do nothing', returning => '*'});
  my $result = ['INSERT INTO "foo" ("bar") VALUES (?)  ON CONFLICT do nothing RETURNING *', 'baz'];
  is_deeply \@sql, $result, 'right query';
  @sql    = $abstract->insert('foo', {bar => 'baz'}, {on_conflict => \['(foo) do update set foo = ?', 'yada']});
  $result = ['INSERT INTO "foo" ("bar") VALUES (?)  ON CONFLICT (foo) do update set foo = ?', 'baz', 'yada'];
  is_deeply \@sql, $result, 'right query';
  @sql    = $abstract->insert('foo', {bar => 'baz'}, {on_conflict => [foo => {foo => 'yada'}]});
  $result = ['INSERT INTO "foo" ("bar") VALUES (?)  ON CONFLICT ("foo") DO UPDATE SET "foo" = ?', 'baz', 'yada'];
  is_deeply \@sql, $result, 'right query';
  @sql    = $abstract->insert('foo', {bar => 'baz'}, {on_conflict => [['foo', 'bar'] => {foo => 'yada'}]});
  $result = ['INSERT INTO "foo" ("bar") VALUES (?)  ON CONFLICT ("foo", "bar") DO UPDATE SET "foo" = ?', 'baz', 'yada'];
  is_deeply \@sql, $result, 'right query';
};

subtest 'Bulk insert' => sub {
  my @sql = $abstract->insert('foo', [{bar => 'baz', yada => 1}, {bar => 'yada', yada => 2}]);
  is_deeply \@sql, ['INSERT INTO "foo" ("bar", "yada") VALUES (?, ?), (?, ?)', 'baz', 1, 'yada', 2], 'right query';
  @sql = $abstract->insert('foo', [{bar => 'baz'}, {yada => 2}]);
  is_deeply \@sql, ['INSERT INTO "foo" ("bar", "yada") VALUES (?, DEFAULT), (DEFAULT, ?)', 'baz', 2], 'right query';
  @sql = $abstract->insert('foo', [{bar => 'baz'}, {bar => 'yada'}], {on_conflict => undef, returning => 'id'});
  is_deeply \@sql, ['INSERT INTO "foo" ("bar") VALUES (?), (?)  ON CONFLICT DO NOTHING RETURNING "id"', 'baz', 'yada'],
    'right query';
  @sql = $abstract->insert('foo', [{bar => [1, 2]}, {bar => {-json => [3]}}, {bar => \'now()'}]);
  is_deeply \@sql, ['INSERT INTO "foo" ("bar") VALUES (?), (?), (now())', [1, 2], {json => [3]}], 'right query';
  @sql = $abstract->insert('foo', ['baz', {-json => [1]}]);
  is_deeply \@sql, ['INSERT INTO "foo" VALUES (?, ?)', 'baz', {json => [1]}], 'right query';
  eval { $abstract->insert('foo', [{bar => 'baz'}, 'yada']) };
  like $@, qr/bulk insert values must all be hash references/, 'right error';
};

subtest 'ON CONFLICT (unsupported value)' => sub {
  eval { $abstract->insert('foo', {bar => 'baz'}, {on_conflict => [[], []]}) };
  like $@, qr/on_conflict value must be in the form \[\$target, \\\%set\]/, 'right error';
  eval { $abstract->insert('foo', {bar => 'baz'}, {on_conflict => {}}) };
  like $@, qr/on_conflict must be undef, an array or a reference to literal SQL/, 'right error';
};

subtest 'ORDER BY' => sub {
  my @sql = $abstract->select('foo', '*', {bar => 'baz'}, {-desc => 'yada'});
  is_deeply \@sql, ['SELECT * FROM "foo" WHERE "bar" = ?  ORDER BY "yada" DESC', 'baz'], 'right query';
  @sql = $abstract->select('foo', '*', {bar => 'baz'}, {order_by => {-desc => 'yada'}});
  is_deeply \@sql, ['SELECT * FROM "foo" WHERE "bar" = ?  ORDER BY "yada" DESC', 'baz'], 'right query';
};

subtest 'LIMIT/OFFSET' => sub {
  my @sql = $abstract->select('foo', '*', undef, {limit => 10, offset => 5});
  is_deeply \@sql, ['SELECT * FROM "foo"  LIMIT ? OFFSET ?', 10, 5], 'right query';
};

subtest 'GROUP BY' => sub {
  my @sql = $abstract->select('foo', '*', undef, {group_by => \'bar, baz'});
  is_deeply \@sql, ['SELECT * FROM "foo"  GROUP BY bar, baz'], 'right query';
  @sql = $abstract->select('foo', '*', undef, {group_by => ['bar', 'baz']});
  is_deeply \@sql, ['SELECT * FROM "foo"  GROUP BY "bar", "baz"'], 'right query';
};

subtest 'HAVING' => sub {
  my @sql = $abstract->select('foo', '*', undef, {group_by => ['bar'], having => {baz => 'yada'}});
  is_deeply \@sql, ['SELECT * FROM "foo"  GROUP BY "bar" HAVING "baz" = ?', 'yada'], 'right query';
  @sql
    = $abstract->select('foo', '*', {bar => {'>' => 'baz'}}, {group_by => ['bar'], having => {baz => {'<' => 'bar'}}});
  my $result = ['SELECT * FROM "foo" WHERE "bar" > ?  GROUP BY "bar" HAVING "baz" < ?', 'baz', 'bar'];
  is_deeply \@sql, $result, 'right query';
};

subtest 'GROUP BY (unsupported value)' => sub {
  eval { $abstract->select('foo', '*', undef, {group_by => {}}) };
  like $@, qr/group_by must be a non-empty array or a reference to literal SQL/, 'right error';
};

subtest 'FOR' => sub {
  my @sql = $abstract->select('foo', '*', undef, {for => 'update'});
  is_deeply \@sql, ['SELECT * FROM "foo"  FOR UPDATE'], 'right query';
  @sql = $abstract->select('foo', '*', undef, {for => \'update skip locked'});
  is_deeply \@sql, ['SELECT * FROM "foo"  FOR update skip locked'], 'right query';
};

subtest 'FOR (unsupported value)' => sub {
  eval { $abstract->select('foo', '*', undef, {for => 'update skip locked'}) };
  like $@, qr/for value "update skip locked" is not allowed/, 'right error';
  eval { $abstract->select('foo', '*', undef, {for => []}) };
  like $@, qr/for must be "update" or a reference to literal SQL/, 'right error';
};

subtest 'AS' => sub {
  my @sql = $abstract->select('foo', ['bar', [bar => 'baz'], 'yada']);
  is_deeply \@sql, ['SELECT "bar", "bar" AS "baz", "yada" FROM "foo"'], 'right query';
  @sql = $abstract->select('foo', ['bar', \'extract(epoch from baz) as baz', 'yada']);
  is_deeply \@sql, ['SELECT "bar", extract(epoch from baz) as baz, "yada" FROM "foo"'], 'right query';
  @sql = $abstract->select('foo', ['bar', \['? as baz', 'test'], 'yada']);
  is_deeply \@sql, ['SELECT "bar", ? as baz, "yada" FROM "foo"', 'test'], 'right query';
};

subtest 'AS (unsupported value)' => sub {
  eval { $abstract->select('foo', [[]]) };
  like $@, qr/field alias must be in the form \[\$name => \$alias\]/, 'right error';
};

subtest 'JSON' => sub {
  my @sql = $abstract->update('foo', {bar => {-json => [1, 2, 3]}});
  is_deeply \@sql, ['UPDATE "foo" SET "bar" = ?', {json => [1, 2, 3]}], 'right query';
  @sql = $abstract->select('foo', '*', {bar => {'=' => {-json => [1, 2, 3]}}});
  is_deeply \@sql, ['SELECT * FROM "foo" WHERE "bar" = ?', {json => [1, 2, 3]}], 'right query';
};

subtest 'JOIN' => sub {
  my @sql = $abstract->select(['foo', ['bar', foo_id => 'id']]);
  is_deeply \@sql, ['SELECT * FROM "foo" JOIN "bar" ON ("bar"."foo_id" = "foo"."id")'], 'right query';
  @sql = $abstract->select(['foo', ['bar', 'foo.id' => 'bar.foo_id']]);
  is_deeply \@sql, ['SELECT * FROM "foo" JOIN "bar" ON ("foo"."id" = "bar"."foo_id")'], 'right query';
  @sql = $abstract->select(['foo', ['bar', 'foo.id' => 'bar.foo_id', 'foo.id2' => 'bar.foo_id2']]);
  is_deeply \@sql,
    ['SELECT * FROM "foo" JOIN "bar" ON ("foo"."id" = "bar"."foo_id" AND "foo"."id2" = "bar"."foo_id2")'],
    'right query';
  @sql = $abstract->select(['foo', ['bar', foo_id => 'id'], ['baz', foo_id => 'id']]);
  my $result
    = ['SELECT * FROM "foo" JOIN "bar" ON ("bar"."foo_id" = "foo"."id") JOIN "baz" ON ("baz"."foo_id" = "foo"."id")'];
  is_deeply \@sql, $result, 'right query';
  @sql = $abstract->select(['foo', [-left => 'bar', foo_id => 'id']]);
  is_deeply \@sql, ['SELECT * FROM "foo" LEFT JOIN "bar" ON ("bar"."foo_id" = "foo"."id")'], 'right query';
  @sql = $abstract->select(['foo', [-right => 'bar', foo_id => 'id']]);
  is_deeply \@sql, ['SELECT * FROM "foo" RIGHT JOIN "bar" ON ("bar"."foo_id" = "foo"."id")'], 'right query';
  @sql = $abstract->select(['foo', [-inner => 'bar', foo_id => 'id']]);
  is_deeply \@sql, ['SELECT * FROM "foo" INNER JOIN "bar" ON ("bar"."foo_id" = "foo"."id")'], 'right query';
  @sql = $abstract->select(['foo', [-left => 'bar', foo_id => 'id', foo_id2 => 'id2', foo_id3 => 'id3']]);
  is_deeply \@sql,
    [
    'SELECT * FROM "foo" LEFT JOIN "bar" ON ("bar"."foo_id" = "foo"."id" AND "bar"."foo_id2" = "foo"."id2" AND "bar"."foo_id3" = "foo"."id3")'
    ], 'right query';
};

subtest 'JOIN (unsupported value)' => sub {
  eval { $abstract->select(['foo', []]) };
  like $@, qr/join must be in the form \[\$table, \$fk => \$pk\]/, 'right error';
};

done_testing();
