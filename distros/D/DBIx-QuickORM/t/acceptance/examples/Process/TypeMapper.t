# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Process/TypeMapper.pm. Whenever an example there changes, change its
# copy here to match: t/acceptance/Examples.t fails while any example has no copy in an example test.
use Test2::V0;

# SYNOPSIS
{
    use DBIx::QuickORM::Dialect;
    use DBIx::QuickORM::Process::TypeMapper;
    use DBIx::QuickORM::Type::JSON;
    use DBIx::QuickORM::Type::UUID;

    my $mysql  = DBIx::QuickORM::Dialect->for_name('mysql');
    my $mapper = DBIx::QuickORM::Process::TypeMapper->new(
        dialect => $mysql,
        types   => ['DBIx::QuickORM::Type::UUID', 'DBIx::QuickORM::Type::JSON'],
    );

    my $db_type = $mapper->db_type_for({name => 'id', type => 'DBIx::QuickORM::Type::UUID'});    # 'binary(16)'

    my $facts = $mysql->field_facts('binary(16)');
    my $uuid  = $mapper->orm_type_for('owner_uuid', $facts);                                     # 'DBIx::QuickORM::Type::UUID'
    my $none  = $mapper->orm_type_for('digest',     $facts);                                     # undef

    is([$db_type, $uuid, $none], ['binary(16)', 'DBIx::QuickORM::Type::UUID', undef], "both directions");
}

done_testing;
