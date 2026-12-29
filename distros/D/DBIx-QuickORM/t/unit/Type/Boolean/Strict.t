# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::TypeMapper;

use DBIx::QuickORM::Type::Boolean::Strict;

my $T = 'DBIx::QuickORM::Type::Boolean::Strict';

isa_ok($T, ['DBIx::QuickORM::Type::Boolean'], "Strict is a Boolean");
ok(takes($T, 'postgresql', on => $_), "It claims '$_'") for qw/boolean bool/;
is(column_for($T, 'mysql'), 'tinyint(1)', "and its columns are written as Boolean's are");
ok(!takes($T, $_,          on => 'tinyint(1)'), "$_: it does not claim tinyint(1)") for qw/mysql mariadb/;
ok(!takes($T, 'sqlserver', on => 'bit'),        "sqlserver: it does not claim bit");
is($T->deflate('true'), 1, "and converts values as Boolean does");
ref_is($T->inflate(0), JSON::PP::false(), "both ways");

done_testing;
