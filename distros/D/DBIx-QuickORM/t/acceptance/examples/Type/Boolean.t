# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Type/Boolean.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use JSON::PP();
use DBIx::QuickORM;
use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Type::Boolean;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    # SYNOPSIS
    my $flags = $orm->temp_table({
        id     => {db_type => 'integer', primary_key => 1},
        active => {type    => 'Boolean'},
    });

    my $row = $flags->handle->insert({id => 1, active => 'true'});

    my $active = $row->field('active');        # JSON::PP::true
    my $stored = $row->raw_field('active');    # 1

    my $label = $active ? 'on' : 'off';                        # 'on'
    my $json  = JSON::PP->new->encode({active => $active});    # {"active":true}

    my $off = $flags->handle->where({active => \0})->count;    # 0

    ref_is($active, JSON::PP::true(), "a true field reads as JSON::PP::true");
    is($stored, 1,                 "and is stored as 1");
    is($label,  'on',              "true in boolean context");
    is($json,   '{"active":true}', "JSON true");
    is($off,    0,                 "no field is false");

    # deflate_in_queries
    {
        my $on = $flags->handle->where({active => 'true'})->count;
        is($on, 1, "'true' in a where matches the true field");
    }

    # db_type_for
    {
        my $db_type = DBIx::QuickORM::Type::Boolean->db_type_for($orm->connection->dialect);    # 'boolean'
        is($db_type, 'boolean', "boolean on PostgreSQL");
    }
};

# base_types
{
    my @types = DBIx::QuickORM::Type::Boolean->base_types;    # ('boolean', 'bool')
    is(\@types, ['boolean', 'bool'], "base_types");
}

# inflated_is_immutable_for_cache
{
    my $shared = DBIx::QuickORM::Type::Boolean->inflated_is_immutable_for_cache;    # 1
    is($shared, 1, "shared");
}

# matches
{
    my $mysql = DBIx::QuickORM::Dialect->for_name('mysql');
    my $flag  = DBIx::QuickORM::Type::Boolean->matches('active', {db_type => 'tinyint(1)'}, $mysql);    # 1
    my $small = DBIx::QuickORM::Type::Boolean->matches('rank',   {db_type => 'tinyint(4)'}, $mysql);    # 0
    is([$flag, $small], [1, 0], "matches");
}

# is_inflated
{
    my $no  = DBIx::QuickORM::Type::Boolean->is_inflated(1);                                            # 0
    my $yes = DBIx::QuickORM::Type::Boolean->is_inflated('true');                                       # 1
    is([$no, $yes], [0, 1], "is_inflated");
}

# inflate
{
    my $type = 'DBIx::QuickORM::Type::Boolean';

    my $true  = $type->inflate('t');                                                                    # JSON::PP::true
    my $false = $type->inflate('');                                                                     # JSON::PP::false. DuckDB returns '' for false

    ref_is($true,  JSON::PP::true(),  "inflate true");
    ref_is($false, JSON::PP::false(), "inflate false");
}

# TO_JSON
{
    my $true = DBIx::QuickORM::Type::Boolean->TO_JSON('t');                                             # JSON::PP::true

    ref_is($true, JSON::PP::true(), "TO_JSON()");
}

# deflate
{
    my $type = 'DBIx::QuickORM::Type::Boolean';

    my @ones  = map { $type->deflate($_) } (1, 'true',  'T', \1, JSON::PP::true);                       # all 1
    my @zeros = map { $type->deflate($_) } (0, 'false', 'f', '', \0, JSON::PP::false);                  # all 0

    is(\@ones, [1, 1, 1, 1, 1], "true values");
    is(\@zeros, [0, 0, 0, 0, 0, 0], "false values");
}

# canonical_key_value
{
    my $key = DBIx::QuickORM::Type::Boolean->canonical_key_value('t');                                  # 1
    is($key, 1, "canonical_key_value");
}

# validate_raw
{
    my $yes = DBIx::QuickORM::Type::Boolean->validate_raw(1);                                           # 1
    my $no  = DBIx::QuickORM::Type::Boolean->validate_raw('true');                                      # 0
    is([$yes, $no], [1, 0], "validate_raw");
}

done_testing;
