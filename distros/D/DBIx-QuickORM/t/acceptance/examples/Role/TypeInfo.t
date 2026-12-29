# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Role/TypeInfo.pm. Whenever an example there changes, change its
# copy here to match: t/acceptance/Examples.t fails while any example has no copy in an example test.
use Test2::V0;

use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Type::UUID;

# SYNOPSIS
{
    use DBIx::QuickORM::Dialect::MySQL;

    DBIx::QuickORM::Dialect::MySQL->append_type_info(common_map => {text_uuid => 'varchar(36)'});

    my $dialect = DBIx::QuickORM::Dialect->for_name('mysql');
    my $db_type = $dialect->type_info->{common_map}->{text_uuid};    # 'varchar(36)'
    is($db_type, 'varchar(36)', "the added entry");

    # type_info
    my $own   = $dialect->db_type_map;                               # the dialect's own entries
    my $whole = $dialect->type_info;                                 # those, and the ones added with append_type_info()
    is([map { $_->{common_map}->{text_uuid} } $own, $whole], [undef, 'varchar(36)'], "with and without what was added");
}

# append_type_info
{
    DBIx::QuickORM::Dialect->for_name('postgresql');
    DBIx::QuickORM::Dialect::PostgreSQL->append_type_info(
        db_types   => {geometry => {category => 'geometry', affinity => 'binary'}},
        common_map => {shape    => 'geometry'},
    );
    DBIx::QuickORM::Type::UUID->append_type_info(patterns => [qr/_guid\z/]);

    is(DBIx::QuickORM::Dialect->for_name('postgresql')->affinity('geometry'), 'binary', "a column type of an extension");
    is(scalar(@{DBIx::QuickORM::Type::UUID->type_info->{patterns}}),          2,        "another pattern");
}

done_testing;
