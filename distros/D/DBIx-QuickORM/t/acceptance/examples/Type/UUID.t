# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Type/UUID.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Type::UUID;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    # SYNOPSIS
    my $uuid = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
    my $ann  = $orm->insert(
        users => {
            name => 'Ann',
            uuid => $uuid,
        },
    );

    my $same = $ann->field('uuid');    # $uuid, a plain string

    is($same, $uuid, "a native uuid column gives the string");

    # deflate_in_queries
    {
        my $ann = $orm->handle('users')->where({uuid => '0190a6e8-1d2c-7c3b-9f00-123456789abc'})->first;
        is($ann->field('name'), 'Ann', "a UUID string finds the row");
    }

    # db_type_for
    {
        my $db_type = DBIx::QuickORM::Type::UUID->db_type_for($orm->connection->dialect);    # 'uuid'
        is($db_type, 'uuid', "uuid on PostgreSQL");
    }
};

# base_types
{
    my @types = DBIx::QuickORM::Type::UUID->base_types;    # ('uuid')
    is(\@types, ['uuid'], "base_types");
}

# inflated_is_immutable_for_cache
{
    my $shared = DBIx::QuickORM::Type::UUID->inflated_is_immutable_for_cache;    # 1
    is($shared, 1, "shared");
}

# is_inflated
{
    my $yes = DBIx::QuickORM::Type::UUID->is_inflated('0190a6e8-1d2c-7c3b-9f00-123456789abc');    # 1
    my $no  = DBIx::QuickORM::Type::UUID->is_inflated('not a uuid');                              # 0
    is([$yes, $no], [1, 0], "is_inflated");
}

# matches
{
    my $owner = DBIx::QuickORM::Type::UUID->matches(
        'owner_uuid',
        {
            affinity => 'binary',
            size     => 16,
        },
    );                                                                                            # 1

    my $count = DBIx::QuickORM::Type::UUID->matches('uuid_count', {affinity => 'numeric'});       # 0

    is([$owner, $count], [1, 0], "matches");
}

# inflate
{
    my $type = 'DBIx::QuickORM::Type::UUID';
    my $uuid = '0190a6e8-1d2c-7c3b-9f00-123456789abc';

    my $bytes = $type->deflate($uuid, {affinity => 'binary'});                                    # 16 bytes
    my $back  = $type->inflate($bytes, {affinity => 'binary'});                                   # $uuid again

    my $text = $type->inflate($uuid, {affinity => 'string'});                                     # $uuid as stored

    is(length($bytes), 16,    "16 bytes");
    is($back,          $uuid, "inflated back to the string");
    is($text,          $uuid, "text as stored");
}

# inflate_is_identity
{
    my $text   = DBIx::QuickORM::Type::UUID->inflate_is_identity({affinity => 'string'});         # 1
    my $binary = DBIx::QuickORM::Type::UUID->inflate_is_identity({affinity => 'binary'});         # 0
    is([$text, $binary], [1, 0], "inflate_is_identity");
}

# deflate
{
    my $type = 'DBIx::QuickORM::Type::UUID';
    my $uuid = '0190a6e8-1d2c-7c3b-9f00-123456789abc';

    my $bytes = $type->deflate($uuid, {affinity => 'binary'});                                    # 16 bytes
    my $text  = $type->deflate($uuid, {affinity => 'string'});                                    # $uuid as given

    is(length($bytes), 16,    "a binary field gets the 16 bytes");
    is($text,          $uuid, "a text field gets the string");
}

# generate_key_value
{
    my $new = DBIx::QuickORM::Type::UUID->generate_key_value;
    like($new, qr/^[0-9a-f]{8}-[0-9a-f]{4}-7/, "a version 7 UUID");
}

# canonical_key_value
{
    my $type = 'DBIx::QuickORM::Type::UUID';
    my $uuid = '0190a6e8-1d2c-7c3b-9f00-123456789abc';

    # each gives $uuid
    my $from_text  = $type->canonical_key_value($uuid);
    my $from_upper = $type->canonical_key_value(uc $uuid);
    my $from_bytes = $type->canonical_key_value($type->deflate($uuid, {affinity => 'binary'}));

    is([$from_text, $from_upper, $from_bytes], [$uuid, $uuid, $uuid], "every form of one UUID gives one key");
}

done_testing;
