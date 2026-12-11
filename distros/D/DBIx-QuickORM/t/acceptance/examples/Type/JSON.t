# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Type/JSON.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Type::JSON;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);
    my $orm         = DBIx::QuickORM->new(credentials => \%credentials);

    # SYNOPSIS
    my $ann = $orm->insert(
        users => {
            name  => 'Ann',
            prefs => {
                theme => 'dark',
                tags  => ['a', 'b'],
            },
        },
    );

    my $theme = $ann->field('prefs')->{theme};    # 'dark'
    my $text  = $ann->raw_field('prefs');         # the JSON text, not decoded

    # a plain string is JSON text, sent as is
    my $bo = $orm->insert(
        users => {
            name  => 'Bo',
            prefs => '{"theme":"light"}',
        },
    );

    # keep a JSON field as text
    my $plain = DBIx::QuickORM->new(
        credentials => \%credentials,
        types       => {users => {prefs => undef}},
    );

    is($theme, 'dark', "a reference is stored as JSON and inflates back");
    like($text, qr/^\{"tags": \["a", "b"\], "theme": "dark"\}\z/, "raw_field gives the text");
    ok($bo, "a plain string is sent as is");
    isa_ok($plain, ['DBIx::QuickORM'], "an ORM that keeps the field as text");

    # db_type_for
    {
        my $db_type = DBIx::QuickORM::Type::JSON->db_type_for($orm->connection->dialect);    # 'jsonb'
        is($db_type, 'jsonb', "jsonb on PostgreSQL");
    }
};

# base_types
{
    my @types = DBIx::QuickORM::Type::JSON->base_types;    # ('json', 'jsonb')
    is(\@types, ['json', 'jsonb'], "base_types");
}

# is_inflated
{
    my $data = DBIx::QuickORM::Type::JSON->is_inflated({a => 1});     # 1
    my $text = DBIx::QuickORM::Type::JSON->is_inflated('{"a":1}');    # undef
    is($data, 1,     "a reference is inflated");
    is($text, undef, "a plain value cannot tell");
}

# inflate_on_each_read
{
    my $each = DBIx::QuickORM::Type::JSON->inflate_on_each_read;      # 1
    is($each, 1, "inflates on each read");
}

# matches
{
    my $named = DBIx::QuickORM::Type::JSON->matches('settings_json', {affinity => 'string'});    # 1
    is($named, 1, "a text field named like json");
}

# inflate
{
    my $data = DBIx::QuickORM::Type::JSON->inflate('{"a":[1,2]}');                               # {a => [1, 2]}
    is($data, {a => [1, 2]}, "decodes");
}

# TO_JSON
{
    my $data = DBIx::QuickORM::Type::JSON->TO_JSON('{"a":[1,2]}');                               # {a => [1, 2]}
    is($data, {a => [1, 2]}, "TO_JSON() decodes");
}

# deflate
{
    my $text = DBIx::QuickORM::Type::JSON->deflate({b => 2, a => 1});                            # '{"a":1,"b":2}'
    my $same = DBIx::QuickORM::Type::JSON->deflate('{"b":2}');                                   # '{"b":2}'
    is($text, '{"a":1,"b":2}', "canonical text");
    is($same, '{"b":2}',       "a plain value as given");
}

# validate_raw
{
    my $yes = DBIx::QuickORM::Type::JSON->validate_raw('{"a":1}');                               # 1
    my $no  = DBIx::QuickORM::Type::JSON->validate_raw('{a:1}');                                 # 0
    is([$yes, $no], [1, 0], "validate_raw");
}

done_testing;
