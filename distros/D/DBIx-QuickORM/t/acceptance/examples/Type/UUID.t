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
    $db->connect->do("CREATE TABLE sessions (id UUID PRIMARY KEY, owner_uuid BYTEA)");
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    # CREATE TABLE sessions (id UUID PRIMARY KEY, owner_uuid BYTEA)

    my $uuid    = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
    my $session = $orm->insert(
        sessions => {
            id         => $uuid,
            owner_uuid => $uuid,
        },
    );

    my $sid   = $session->field('id');            # the string, from a native uuid column
    my $owner = $session->field('owner_uuid');    # the string, stored as 16 bytes

    my $fresh = $orm->insert(sessions => {owner_uuid => $uuid});    # id gets a new version 7 UUID

    like($fresh->field('id'), qr/^[0-9a-f]{8}-[0-9a-f]{4}-7/, "a left-out key gets a version 7 UUID");
    is($sid,                                      $uuid, "a native uuid column");
    is($owner,                                    $uuid, "a binary column named like a UUID");
    is(length($session->raw_field('owner_uuid')), 16,    "holds the 16 bytes");
};

# deflate and inflate
{
    my $uuid = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
    my $type = 'DBIx::QuickORM::Type::UUID';

    my $bytes = $type->deflate($uuid, {affinity => 'binary'});    # 16 bytes
    my $back  = $type->inflate($bytes, {affinity => 'binary'});   # $uuid again

    my $text = $type->deflate($uuid, {affinity => 'string'});     # $uuid as given
    my $same = $type->inflate($text, {affinity => 'string'});     # $uuid as stored

    is(length($bytes), 16,    "a binary field gets the 16 bytes");
    is($back,          $uuid, "which inflate turns back into the string");
    is($text,          $uuid, "a text field gets the string as given");
    is($same,          $uuid, "and inflates it as stored");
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
