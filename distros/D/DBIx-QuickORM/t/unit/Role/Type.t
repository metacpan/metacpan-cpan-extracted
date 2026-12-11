# Test origin: AI
use Test2::V0;

use Role::Tiny();
use DBIx::QuickORM::Role::Type;

package My::Type {
    use Role::Tiny::With qw/with/;
    sub inflate { "in:$_[1]" }
    sub deflate { "out:$_[1]" }
    with 'DBIx::QuickORM::Role::Type';
}

ok(My::Type->DOES('DBIx::QuickORM::Role::Type'), "A class with inflate and deflate consumes the role");
is(My::Type->is_inflated('x'), undef, "is_inflated cannot tell by default");
is(My::Type->deflate_in_queries, 0, "Query values are sent as given by default");

subtest deflate_in_queries => sub {
    require DBIx::QuickORM::Type::UUID;
    require DBIx::QuickORM::Type::DateTime;
    require DBIx::QuickORM::Type::JSON;
    is(DBIx::QuickORM::Type::UUID->deflate_in_queries,     1, "UUID deflates query values");
    is(DBIx::QuickORM::Type::DateTime->deflate_in_queries, 1, "DateTime deflates query values");
    is(DBIx::QuickORM::Type::JSON->deflate_in_queries,     0, "JSON does not");
};
ok(!My::Type->can($_), "The role provides no '$_'") for qw/base_types matches/;

subtest TO_JSON => sub {
    my $raw = \"raw";
    ref_is(My::Type->TO_JSON({}, undef, $raw), $raw, "TO_JSON() returns the raw value, its last argument, unchanged by default");
    ref_is(My::Type->TO_JSON($raw),            $raw, "with only the raw value too");

    my $obj = bless {}, 'My::Type';
    ref_is($obj->TO_JSON, $obj, "and as TO_JSON() called on the object itself, with no arguments");
};

subtest cache_facts => sub {
    is(My::Type->inflated_is_immutable_for_cache, 0, "Inflated values are not immutable by default");
    is(My::Type->inflate_is_identity({}),         0, "and inflate is not taken to be the identity");

    my $data = {a => [1, {b => 2}]};
    my $copy = My::Type->clone_inflated($data);
    is($copy, $data, "clone_inflated copies the value");
    ok($copy != $data && $copy->{a} != $data->{a} && $copy->{a}->[1] != $data->{a}->[1], "deeply, sharing no reference");
    is(My::Type->clone_inflated('x'),   'x',   "A plain value is returned as it is");
    is(My::Type->clone_inflated(undef), undef, "so is undef");
    like(
        dies {
            My::Type->clone_inflated({code => sub { 1 }})
        },
        qr/^My::Type cannot copy an inflated value with Storable::dclone, so it needs its own clone_inflated\(\) or a true inflated_is_immutable_for_cache\(\)/,
        "A value dclone cannot copy croaks",
    );
};

subtest _for_field => sub {
    is(My::Type->_for_field({table => 'users', name => 'id'}), ' for users.id', "Table and name give table.field");
    is(My::Type->_for_field({name  => 'id'}),                  ' for id',       "A name alone gives the field");
    is(My::Type->_for_field({table => 'users'}),               '',              "Nothing without a name");
    is(My::Type->_for_field(undef), '', "Nothing without a record");
};

like(
    dies { Role::Tiny->apply_roles_to_package('My::Half', 'DBIx::QuickORM::Role::Type') },
    qr/missing inflate, deflate/,
    "inflate and deflate are required",
);

is(My::Type->db_type_for('dialect'), undef, "db_type_for is undef by default");

subtest db_type_for => sub {
    package My::Type::Short {
        use Role::Tiny::With qw/with/;
        sub inflate { $_[1] }
        sub deflate { $_[1] }
        sub db_type_for { $_[1]->name =~ m/^(?:MySQL|MariaDB)\z/ ? 'varchar(255)' : 'text' }
        with 'DBIx::QuickORM::Role::Type';
    }

    require DBIx::QuickORM::Dialect;
    my %D = map { ($_ => DBIx::QuickORM::Dialect->for_name($_)) } qw/postgresql mariadb/;

    is($D{postgresql}->column_type({name => 'code', type => 'My::Type::Short'}), 'text',         "A column with only a type gets the type's db_type_for for the dialect");
    is($D{mariadb}->column_type({name => 'code', type => 'My::Type::Short'}),    'varchar(255)', "which may differ per dialect");
    is($D{mariadb}->column_type({name => 'code', type => 'My::Type::Short', db_type => 'char(8)'}), 'char(8)', "A db_type of the column's own wins");
    like(
        dies { $D{postgresql}->column_type({name => 'code', type => 'My::Type'}) },
        qr/^The column 'code' has no type for PostgreSQL \(My::Type names none\)\. Give it a 'db_type'/,
        "A type whose db_type_for gives none croaks, naming the type",
    );
};

done_testing;
