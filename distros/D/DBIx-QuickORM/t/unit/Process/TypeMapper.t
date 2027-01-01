# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::TypeMapper;

use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Process::TypeMapper;
use DBIx::QuickORM::Type::UUID;
use DBIx::QuickORM::Type::JSON;
use DBIx::QuickORM::Type::DateTime;

{

    package TM::Base;
    use Role::Tiny::With qw/with/;
    sub inflate { $_[1] }
    sub deflate { $_[1] }
    with 'DBIx::QuickORM::Role::Type';

    package TM::IP;
    use parent -norequire, 'TM::Base';

    sub db_type_map {
        return {
            common_names => ['ip_address'],
            dialects     => {postgresql => 'inet', nosuchdb => 'ip'},
            db_types     => ['varchar.45'],
            claims       => [{postgresql => 'inet', nosuchdb => 'ip'}],
            patterns     => [qr/_ip\z/],
        };
    }

    # Stores UUIDs as text on a dialect that has the common name text_uuid. Nothing else changes.
    package TM::Text::MySQL;
    use parent -norequire, 'DBIx::QuickORM::Dialect::MySQL';
    BEGIN { require DBIx::QuickORM::Dialect::MySQL }

    package TM::TextUUID;
    use parent -norequire, 'DBIx::QuickORM::Type::UUID';
    sub db_type_map { return {%{$_[0]->SUPER::db_type_map}, common_names => [qw/text_uuid uuid/]} }

    package TM::Short;
    use parent -norequire, 'TM::Base';
    sub db_type_map { {common_names => [qw/indexed_text text/]} }

    package TM::Named;
    use parent -norequire, 'TM::Base';
    sub db_type_map { {patterns => [qr/^email\z/]} }

    package TM::Sized;
    use parent -norequire, 'TM::Base';
    sub db_type_map { {db_types => [qw/varchar.100000 varchar decimal.5 nosuch text/]} }
}

subtest order => sub {
    is(column_for('TM::IP', 'postgresql'), 'inet',        "The type's entry for the dialect");
    is(column_for('TM::IP', 'mysql'),      'varchar(45)', "With no entry for the dialect, one of the type's likely column types is used");
    is(column_for('TM::IP', 'postgresql', {ip_address => 'cidr'}), 'cidr', "column_types comes first");

    is(column_for('TM::Short', 'mariadb'), 'varchar(255)', "The dialect's column type for a common name");
    is(column_for('TM::Short', 'mariadb', {indexed_text => {postgresql => 'citext'}}), 'varchar(255)', "A column_types entry for another database is not used");
    is(column_for('TM::Short', 'mariadb', {indexed_text => undef}),                    'longtext',     "undef skips a name");

    my $mapper = DBIx::QuickORM::Process::TypeMapper->new(dialect => DBIx::QuickORM::Dialect->for_name('sqlite'));
    is($mapper->db_type_for({name => 'c', type => 'TM::IP', db_type => 'char(8)'}), 'char(8)', "The column's own db_type wins");
    is($mapper->db_type_for({name => 'c', db_type => {postgresql => 'text', any => 'blob'}}), 'blob', "picked for the dialect");
};

subtest db_types => sub {
    is(column_for('TM::Sized', 'mysql'),      'longtext',        "Skips every db_types entry that the database cannot use");
    is(column_for('TM::Sized', 'postgresql'), 'varchar(100000)', "The first that fits is used");
};

subtest text_uuid => sub {
    TM::Text::MySQL->append_type_info(common_map => {text_uuid => 'varchar(36)'});
    my $mysql = TM::Text::MySQL->new(server_version => 9_000_000);
    is(column_for('TM::TextUUID',               $mysql),       'varchar(36)', "A subclass that asks for its own common name gets it");
    is(column_for('DBIx::QuickORM::Type::UUID', $mysql),       'binary(16)',  "UUID itself is not changed");
    is(column_for('TM::TextUUID',               'postgresql'), 'uuid',        "and a database without the name falls back to uuid");
    ok(takes('TM::TextUUID', $mysql, owner_uuid => 'varchar(36)'), "It still takes a UUID column by name");
};

subtest reading => sub {
    ok(takes('TM::IP',    'postgresql', x      => 'inet'),        "A claim for the dialect");
    ok(!takes('TM::IP',   'mysql',      x      => 'inet'),        "A claim for one dialect does not apply to another");
    ok(takes('TM::IP',    'mysql',      src_ip => 'varchar(45)'), "A name that fits, on a column that fits");
    ok(takes('TM::IP',    'mysql',      src_ip => 'text'),        "or that has no size");
    ok(!takes('TM::IP',   'mysql',      src_ip => 'varchar(9)'),  "but not of another size");
    ok(!takes('TM::IP',   'mysql',      src_ip => 'integer'),     "or another sort of data");
    ok(takes('TM::Named', 'mysql',      email  => $_),            "With no db_types the name is enough ($_)") for qw/text integer/;

    my $UUID = 'DBIx::QuickORM::Type::UUID';
    ok(takes($UUID,                         'duckdb',     x          => 'guid'),          "A claim covers other names of the column type");
    ok(!takes($UUID,                        'postgresql', x          => 'uuid[]'),        "An array is not claimed");
    ok(!takes($UUID,                        'postgresql', uuid       => 'text[]'),        "or matched by name");
    ok(!takes($UUID,                        'postgresql', uuid_count => 'numeric(20,4)'), "A decimal is not matched by name");
    ok(!takes('DBIx::QuickORM::Type::JSON', 'mariadb',    body       => 'longtext'),      "JSON does not take every longtext column on MariaDB");

    my $mapper = DBIx::QuickORM::Process::TypeMapper->new(dialect => DBIx::QuickORM::Dialect->for_name('postgresql'), types => ['TM::Named', $UUID]);
    is($mapper->orm_type_for(email => {db_type => 'uuid', type => 'uuid', affinity => 'string'}), 'TM::Named', "The first type that fits is used");
    is($mapper->orm_type_for(x     => {}),                                                        undef,       "A record with no column type gets none");

    # A mapper keeps what it works out for a column type. The field's name and the size still count.
    my $many  = DBIx::QuickORM::Process::TypeMapper->new(dialect => DBIx::QuickORM::Dialect->for_name('mysql'), types => ['TM::IP', $UUID]);
    my @asked = ([title => 'varchar(45)', undef], [src_ip => 'varchar(45)', 'TM::IP'], [src_ip => 'varchar(9)', undef], [row_uuid => 'varchar(36)', $UUID], [row_uuid => 'varchar(45)', undef]);
    is([map { $many->orm_type_for($_->[0] => $many->dialect->field_facts($_->[1])) } @asked, reverse @asked], [map { $_->[2] } @asked, reverse @asked], "One mapper gives each field its own answer, in any order");
};

# Dates, JSON, UUIDs, enums and more have the affinity 'string', as text has. Only a text column can hold any of them.
subtest sorts_of_text => sub {
    {

        package TM::Note;
        use parent -norequire, 'TM::Base';
        sub db_type_map { {db_types => ['text'], patterns => [qr/_note\z/]} }

        package TM::Level;
        use parent -norequire, 'TM::Base';
        sub db_type_map { {db_types => [qw/text enum/], patterns => [qr/_level\z/]} }

        package TM::When;
        use parent -norequire, 'TM::Base';
        sub db_type_map { {db_types => ['timestamp'], patterns => [qr/_at\z/]} }
    }

    my ($UUID, $JSON, $DT) = map { "DBIx::QuickORM::Type::$_" } qw/UUID JSON DateTime/;
    my @cases = (
        [postgresql => 'jsonb',                    uuid_map       => $JSON],
        [postgresql => 'timestamp with time zone', uuid_issued_at => $DT],
        [postgresql => 'timestamp with time zone', json_synced_at => $DT],
        [postgresql => 'inet',                     uuid_host      => undef],
        [mysql      => "enum('on','off')",         json_mode      => undef],
        [sqlite     => 'json',                     uuid_map       => $JSON],
        [sqlite     => 'JSONB',                    uuid_map       => $JSON],
        [sqlite     => 'TIME',                     json_sync_time => undef],
        [sqlite     => 'TIMESTAMP',                json_synced_at => $DT],      # SQLite's list does not have this name
        [exasol     => 'HASHTYPE(32 BYTE)',        json_digest    => undef],
        [postgresql => 'text',                     uuid_map       => $UUID],
        [postgresql => 'text',                     map_json       => $JSON],
        [postgresql => 'mood',                     json_mood      => $JSON],    # an enum type of the user, which the dialect does not list
    );
    for my $case (@cases) {
        my ($dialect, $db_type, $name, $want) = @$case;
        my $mapper = DBIx::QuickORM::Process::TypeMapper->new(dialect => DBIx::QuickORM::Dialect->for_name($dialect), types => [$UUID, $JSON, $DT]);
        is($mapper->orm_type_for($name => $mapper->dialect->field_facts($db_type)), $want, "The type of a $db_type column named $name on $dialect");
    }

    ok(takes('TM::Id',    'postgresql', row_id   => 'text'),          "A type that lists uuid takes a text column by name");
    ok(!takes('TM::Id',   'postgresql', row_id   => 'jsonb'),         "but not a JSON column");
    ok(!takes('TM::Note', 'mysql',      my_note  => "enum('a','b')"), "A type that lists only text does not take an enum");
    ok(takes('TM::Level', 'mysql',      my_level => "enum('a','b')"), "A type that lists enum does");
    ok(takes('TM::When',  'sqlite',     sent_at  => 'datetime'),      "A type that lists a name which SQLite does not have still takes a date column by name");
};

subtest errors => sub {
    like(dies { column_for('TM::Base', 'postgresql') },                                                                                                                            qr/^The column 'c' has no type for PostgreSQL \(db_type_map\(\) on TM::Base lists no column types\)\. Give it a 'db_type'/,                                 "A type with an empty map");
    like(dies { column_for('TM::Short', 'postgresql', {indexed_text => undef, text => undef}) },                                                                                   qr/^The column 'c' has no type for PostgreSQL \(no column type found for any of the names that TM::Short uses: indexed_text, text\)\. Give it a 'db_type'/, "A type whose names have no column type");
    like(dies { DBIx::QuickORM::Process::TypeMapper->new(dialect => DBIx::QuickORM::Dialect->for_name('sqlite'))->db_type_for({name => 'c', db_type => {postgresql => 'text'}}) }, qr/^The column 'c' has no type for SQLite\. Give it a 'db_type'/,                                                                                           "A column with neither");
};

# A type recognizes by name the columns that schema building writes for it.
subtest round_trip => sub {
    {

        package TM::Price;
        use parent -norequire, 'TM::Base';
        sub db_type_map { {db_types => ['decimal'], patterns => [qr/_price\z/]} }

        package TM::Upper;
        use parent -norequire, 'TM::Base';
        sub db_type_map { {db_types => [qw/DECIMAL TEXT/]} }

        package TM::Flag;
        use parent -norequire, 'TM::Base';
        sub db_type_map { {db_types => ['boolean'], patterns => [qr/_flag\z/]} }

        package TM::Id;
        use parent -norequire, 'TM::Base';
        sub db_type_map { {db_types => ['uuid'], patterns => [qr/_id\z/]} }

        package TM::Bare;
        use parent -norequire, 'TM::Base';
        sub db_type_map { {db_types => [qw/varchar char text/]} }
    }

    for my $dialect (qw/sqlite duckdb postgresql mysql mariadb firebird oracle sqlserver exasol/) {
        for my $case ([Price => 'unit_price'], [Flag => 'on_flag'], [Id => 'row_id']) {
            my ($type, $name) = ("TM::$case->[0]", $case->[1]);
            my $db_type = column_for($type, $dialect);
            ok(takes($type, $dialect, $name => $db_type), "$type takes the $db_type column that it writes on $dialect");
        }
        is(column_for('TM::Upper', $dialect), column_for('TM::Price', $dialect), "An upper case name gets the same column type on $dialect");

        my ($UUID, $uuid_column) = ('DBIx::QuickORM::Type::UUID', column_for('DBIx::QuickORM::Type::UUID', $dialect));
        ok(takes($UUID, $dialect, owner_uuid => $uuid_column), "UUID takes the $uuid_column column that it writes on $dialect");
    }
    ok(!takes('DBIx::QuickORM::Type::UUID', 'exasol', digest     => 'HASHTYPE(16 BYTE)'), "but not one with another name");
    ok(!takes('DBIx::QuickORM::Type::UUID', 'exasol', owner_uuid => 'HASHTYPE(20 BYTE)'), "or another size");
    ok(!takes('DBIx::QuickORM::Type::UUID', 'exasol', owner_uuid => 'VARCHAR(16) UTF8'),  "or a text column of 16 characters");

    my $mapper = DBIx::QuickORM::Process::TypeMapper->new(dialect => DBIx::QuickORM::Dialect->for_name('sqlite'), types => ['TM::Price'], column_types => {decimal => 'blob'});
    is($mapper->orm_type_for(old_price => {db_type => 'blob', type => 'blob', affinity => 'binary'}), undef,        "column_types does not change which columns a type takes");
    is(column_for('TM::Price', 'sqlite'),                                                             'text',       "SQLite stores a decimal as text");
    is(column_for('TM::Upper', 'mysql', {decimal => undef, text => 'mediumtext'}),                    'mediumtext', "column_types applies to upper case names");
    ok(takes('TM::Price', 'sqlite', old_price => 'decimal(10,2)'), "and a column of the type it names");
    ok(!takes('TM::Id',   'mysql',  row_id    => 'binary(20)'),    "but not of another size");

    is(column_for('TM::Bare', 'sqlserver'), 'nvarchar(max)', "A type that holds one character without a size is skipped");
};

subtest unlisted_column_type => sub {
    my $dialect = DBIx::QuickORM::Dialect->for_name('sqlite');
    my $mapper  = DBIx::QuickORM::Process::TypeMapper->new(dialect => $dialect);
    is($mapper->orm_type_for(shape => {db_type => 'zork', type => 'zork', affinity => 'string'}), undef, "No type takes the field");
    is($dialect->type_facts('zork'),                                                              undef, "and the dialect still does not list its column type");
};

done_testing;
