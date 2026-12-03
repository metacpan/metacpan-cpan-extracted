# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Type::Boolean::Strict;

my $T = 'DBIx::QuickORM::Type::Boolean::Strict';

isa_ok($T, ['DBIx::QuickORM::Type::Boolean'], "Strict is a Boolean");
is([$T->base_types], ['boolean', 'bool'], "It claims the boolean base types");
ok(!$T->matches(on => {db_type => 'tinyint(1)'}, DBIx::QuickORM::Dialect->for_name($_)), "$_: it does not claim tinyint(1)") for qw/mysql mariadb/;
is($T->deflate('true'), 1, "and converts values as Boolean does");
ref_is($T->inflate(0), JSON::PP::false(), "both ways");

done_testing;
