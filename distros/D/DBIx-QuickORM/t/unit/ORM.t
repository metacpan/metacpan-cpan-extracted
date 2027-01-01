# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use File::Temp ();
use DBIx::QuickORM::Test::ORM;
use DBIx::QuickORM::Test::ListORM;

my $ORGROW = 'DBIx::QuickORM::Test::ORM::OrgRow';
my $USERS  = 'DBIx::QuickORM::Test::ORM::Users';

sub dbh {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do($_)
        for (
        "CREATE TABLE orgs (id INTEGER NOT NULL PRIMARY KEY, name VARCHAR(20))",
        "CREATE TABLE users (id INTEGER NOT NULL PRIMARY KEY, org_ref INTEGER, name VARCHAR(20), bio VARCHAR(40), prefs VARCHAR(100))",
        "CREATE TABLE audit (id INTEGER NOT NULL PRIMARY KEY, payload VARCHAR(40))",
        );
    return $dbh;
}

# Compile and run a package from source, as loading its module would.
sub load {
    my ($code) = @_;
    eval "$code\n;1" or die $@;
}

subtest namespace => sub {
    my $orm = DBIx::QuickORM::Test::ORM->new(dbh => dbh());
    isa_ok($orm, ['DBIx::QuickORM::ORM', 'DBIx::QuickORM'], "new builds the ORM class");

    my $map = $orm->db_map;
    is($map->table_ref('users')->{row_class},      $USERS,                        "A table and row class is its table's row class");
    is($map->table_ref('orgs')->{row_class},       $ORGROW,                       "A table class names another row class");
    is($map->table_ref('users')->{default_fields}, [qw/id name org_ref prefs/],   "The table class's omit replaces the orm block's for its table");
    is($map->table_ref('audit')->{default_fields}, ['id'],                        "The orm block's omit for another table stays");
    is($map->field(users => 'prefs')->{orm_type},  'DBIx::QuickORM::Type::JSON',  "type");
    is($map->table_ref('users')->{fk},             {orgs => [{org_ref => 'id'}]}, "fk");
    ok(!exists($map->table_ref('audit')->{row_class}), "A table without a class keeps the ORM's row class");
    is($orm->row_class,    'DBIx::QuickORM::Test::Row', "override() gives new() arguments");
    is($orm->retain_cache, 1,                           "and so do the orm keywords");
    ok($INC{'DBIx/QuickORM/Test/ORM/OrgRow.pm'}, "Every module under the namespace is loaded, table class or not");

    load('package DSLT::NsORM; use DBIx::QuickORM::DSL qw/:orm/; orm { tables "DBIx::QuickORM::Test::ORM" };');
    my $ns = DSLT::NsORM->new(dbh => dbh());
    is($ns->db_map->table_ref('users')->{row_class}, $USERS,                "'tables' names another namespace");
    is($ns->row_class,                               'DBIx::QuickORM::Row', "with nothing else from that namespace's ORM class");
};

subtest list => sub {
    my $orm = DBIx::QuickORM::Test::ListORM->new(dbh => dbh());
    my $map = $orm->db_map;
    is($map->table_ref('orgs')->{row_class}, $ORGROW, "A listed table class is used");
    ok(!exists($map->table_ref('users')->{$_}), "one not listed is not ('$_')") for qw/row_class default_fields/;
    is($orm->row_class, undef, "row_class undef in the orm block");
};

subtest precedence => sub {
    my $orm = DBIx::QuickORM::Test::ORM->new(
        dbh          => dbh(),
        row_class    => 'DBIx::QuickORM::Row',
        retain_cache => 0,
        omit         => {users => ['prefs']},
        types        => {audit => {payload => 'JSON'}},
    );
    my $map = $orm->db_map;
    is($orm->row_class,                             'DBIx::QuickORM::Row',        "new() beats override()");
    is($orm->retain_cache,                          0,                            "and the orm keywords");
    is($map->table_ref('users')->{default_fields},  [qw/bio id name org_ref/],    "and a table class, per table");
    is($map->table_ref('audit')->{default_fields},  ['id'],                       "leaving the tables it does not name");
    is($map->field(users => 'prefs')->{orm_type},   'DBIx::QuickORM::Type::JSON', "A table class's types survive new() types for another table");
    is($map->field(audit => 'payload')->{orm_type}, 'DBIx::QuickORM::Type::JSON', "beside new()'s");

    my $hash = DBIx::QuickORM::Test::ORM->new({dbh => dbh(), row_classes => {orgs => undef}});
    is($hash->db_map->table_ref('orgs')->{row_class},  undef,  "new() takes a hashref too");
    is($hash->db_map->table_ref('users')->{row_class}, $USERS, "and other tables keep their table class's row class");

    my $fields = DBIx::QuickORM::Test::ORM->new(dbh => dbh(), default_fields => {users => ['name']}, omit => {orgs => ['name']});
    is($fields->db_map->table_ref('users')->{default_fields}, ['id', 'name'], "new()'s default_fields replaces a table class's omit for that table");
    is($fields->db_map->table_ref('orgs')->{default_fields},  ['id'],         "new()'s omit applies beside it");
    is($fields->db_map->table_ref('audit')->{default_fields}, ['id'],         "and the orm block's omit for other tables stays");

    load('package DSLT::Fields; use DBIx::QuickORM::DSL qw/:table/; table audit => sub { default_fields qw/payload/ };');
    load('package DSLT::FieldsORM; use DBIx::QuickORM::DSL qw/:orm/; orm { tables ["DSLT::Fields"]; override(omit => {audit => ["payload"]}) };');
    is(DSLT::FieldsORM->new(dbh => dbh())->db_map->table_ref('audit')->{default_fields}, ['id', 'payload'], "A table class's default_fields replaces the orm block's omit");
};

subtest deep_merge => sub {
    load('package DSLT::Deep; use DBIx::QuickORM::DSL qw/:table/; table users => sub { type bio => "JSON"; type prefs => "JSON"; fk orgs => {org_ref => "id"} };');
    load('package DSLT::DeepORM; use DBIx::QuickORM::DSL qw/:orm/; orm { tables ["DSLT::Deep"] };');

    my $map = DSLT::DeepORM->new(
        dbh   => dbh(),
        types => {users => {name  => 'JSON', bio => undef}},
        fks   => {users => {audit => [{bio => 'id'}]}},
    )->db_map;
    is($map->field(users  => 'prefs')->{orm_type}, 'DBIx::QuickORM::Type::JSON', "new() typing other fields of a table keeps the table class's type for this one");
    is($map->field(users  => 'name')->{orm_type},  'DBIx::QuickORM::Type::JSON', "beside new()'s");
    ok(!$map->field(users => 'bio')->{orm_type}, "new()'s entry for a field replaces the table class's");
    is($map->table_ref('users')->{fk}, {orgs => [{org_ref => 'id'}], audit => [{bio => 'id'}]}, "fks merge per target table");

    my $fk = DSLT::DeepORM->new(dbh => dbh(), fks => {users => {orgs => [{bio => 'id'}]}})->db_map;
    is($fk->table_ref('users')->{fk}, {orgs => [{bio => 'id'}]}, "new()'s keys to a target table replace the table class's to it");
};

subtest read_back => sub {
    load('package DSLT::WriteORM; use DBIx::QuickORM::DSL qw/:orm/; orm { read_back "off"; override(read_back => {orgs => "txn"}); table users => sub { read_back "full" } };');

    my $lists = sub {
        my $map = $_[0]->db_map;
        [$_[0]->read_back, map { $map->table_ref($_)->{read_back} } qw/orgs users/];
    };

    is($lists->(DSLT::WriteORM->new(dbh => dbh())), ['off', 'txn', 'full'], "read_back merges per key: the orm block's -default, override(), then the table");
    is($lists->(DSLT::WriteORM->new(dbh => dbh(), read_back => 'strict')),         ['strict', 'txn', 'full'], "A plain mode given to new() replaces only -default");
    is($lists->(DSLT::WriteORM->new(dbh => dbh(), read_back => {users => 'txn'})), ['off',    'txn', 'txn'],  "and new()'s table entries replace the class's");
};

subtest view_pk => sub {
    my $dbh = dbh();
    $dbh->do("CREATE VIEW names AS SELECT id, name FROM users");
    load('package DSLT::Names; use DBIx::QuickORM::DSL qw/:view/; view names => sub { pk "id" };');
    load('package DSLT::NamesORM; use DBIx::QuickORM::DSL qw/:orm/; orm { tables ["DSLT::Names"] };');
    is(DSLT::NamesORM->new(dbh => $dbh)->db_map->pk('names'), ['id'], "A view class's pk becomes the view's primary key");

    load('package DSLT::NamesAsTable; use DBIx::QuickORM::DSL qw/:table/; table "names";');
    load('package DSLT::NamesTableORM; use DBIx::QuickORM::DSL qw/:orm/; orm { tables ["DSLT::NamesAsTable"] };');
    like(dies { DSLT::NamesTableORM->new(dbh => $dbh) }, qr/DSLT::NamesAsTable declares 'names' with 'table', but it is a view\. Declare it with 'view'/, "A table block on a view croaks");

    load('package DSLT::UsersAsView; use DBIx::QuickORM::DSL qw/:view/; view "users";');
    load('package DSLT::UsersViewORM; use DBIx::QuickORM::DSL qw/:orm/; orm { tables ["DSLT::UsersAsView"] };');
    like(dies { DSLT::UsersViewORM->new(dbh => $dbh) }, qr/DSLT::UsersAsView declares 'users' with 'view', but it is a table\. Declare it with 'table'/, "and a view block on a table");

    like(dies { load('package DSLT::Both; use DBIx::QuickORM::DSL qw/:table :view/;') }, qr/cannot be both a table class and a view class/, ":table and :view never share a package");
};

subtest table_pk => sub {
    my $dbh = dbh();
    $dbh->do("CREATE TABLE tags (tag VARCHAR(20) NOT NULL UNIQUE, note VARCHAR(20))");
    load('package DSLT::Tags; use DBIx::QuickORM::DSL qw/:table/; table tags => sub { pk "tag" };');
    load('package DSLT::TagsORM; use DBIx::QuickORM::DSL qw/:orm/; orm { tables ["DSLT::Tags"] };');
    my $orm = DSLT::TagsORM->new(dbh => $dbh);
    is($orm->db_map->pk('tags'), ['tag'], "pk declares a key for a table the database gives none");
    $orm->handle('tags')->insert({tag => 'a', note => 'x'});
    my $row = $orm->handle('tags')->find('a');
    $row->update({note => 'y'});
    is($orm->handle('tags')->find('a')->field('note'), 'y', "so find and row writes work on it");

    load('package DSLT::UsersPK; use DBIx::QuickORM::DSL qw/:table/; table users => sub { pk "name" };');
    load('package DSLT::UsersPKORM; use DBIx::QuickORM::DSL qw/:orm/; orm { tables ["DSLT::UsersPK"] };');
    like(dies { DSLT::UsersPKORM->new(dbh => dbh()) }, qr/^The table 'users' already has a primary key \(id\), so neither 'pks' nor the 'pk' of a table sub can set another at/, "A table with a primary key takes no pk");
};

subtest override_where_builders => sub {
    load('package DSLT::WhereORM; use DBIx::QuickORM::DSL qw/:orm/; orm { override(where_builders => ["DBIx::QuickORM::WhereBuilder::SQLAbstract"]) };');
    is(DSLT::WhereORM->new(dbh => dbh())->where_builders, ['DBIx::QuickORM::WhereBuilder::SQLAbstract'], "override() takes where_builders");
};

subtest override_row_namespace => sub {
    load('package DSLT::RowNSORM; use DBIx::QuickORM::DSL qw/:orm/; orm { override(row_namespace => "DBIx::QuickORM::Test::RowNS") };');
    my $orm = DSLT::RowNSORM->new(dbh => dbh());
    is($orm->db_map->table_ref('users')->{row_class}, 'DBIx::QuickORM::Test::RowNS::Users', "override() takes row_namespace");
    ok(!exists $orm->db_map->table_ref('orgs')->{row_class}, "a table without a module keeps the default");

    load('package DSLT::RowNameORM; use DBIx::QuickORM::DSL qw/:orm/; orm { override(row_namespace => "DBIx::QuickORM::Test::RowNS", row_class_name => sub { $_[0] eq "orgs" ? "Users" : undef }) };');
    my $named = DSLT::RowNameORM->new(dbh => dbh());
    is($named->db_map->table_ref('orgs')->{row_class}, 'DBIx::QuickORM::Test::RowNS::Users', "override() takes row_class_name");
    ok(!exists $named->db_map->table_ref('users')->{row_class}, "undef from it keeps the default");
};

subtest override_generate_row_classes => sub {
    load('package DSLT::GenORM; use DBIx::QuickORM::DSL qw/:orm/; orm { override(generate_row_classes => "DSLT::GenRows") };');
    my $orm = DSLT::GenORM->new(dbh => dbh());
    is($orm->db_map->table_ref('orgs')->{row_class}, 'DSLT::GenRows::Orgs', "override() takes generate_row_classes");

    my $ns = DSLT::GenORM->new(dbh => dbh(), row_namespace => 'DBIx::QuickORM::Test::RowNS');
    is($ns->generate_row_classes->{namespace},       'DSLT::GenRows',                      "row_namespace given to new() keeps override(generate_row_classes)");
    is($ns->db_map->table_ref('users')->{row_class}, 'DBIx::QuickORM::Test::RowNS::Users', "and a table takes the row_namespace class first");
    is($ns->db_map->table_ref('orgs')->{row_class},  'DSLT::GenRows::Orgs',                "then a generated one");

    my $gen = DSLT::RowNSORM->new(dbh => dbh(), generate_row_classes => 'DSLT::GenRows');
    is($gen->row_namespace,                           'DBIx::QuickORM::Test::RowNS',        "generate_row_classes given to new() keeps override(row_namespace)");
    is($gen->db_map->table_ref('users')->{row_class}, 'DBIx::QuickORM::Test::RowNS::Users', "and both apply");
};

subtest generate_offline => sub {
    load(<<'    EOT');
        package DSLT::GenViewORM;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm {
            override(generate_row_classes => 'DSLT::GenViewRows');
            table t => schema {
                column id => sub { db_type 'integer'; primary_key };
                column n  => sub { db_type 'integer' };
            };
            view hv => schema {
                view_sql any => sub { $_[0]->handle('t')->fields(['id', 'n']) }, depends => ['t'];
            };
        };
    EOT

    ok(DSLT::GenViewORM->build_sql(dialect => 'sqlite'), "build_sql() compiles the view through an internal ORM");
    ok(!DSLT::GenViewRows::T->can('new'),                "The internal ORM generates no classes");

    my $orm = DSLT::GenViewORM->offline(dialect => 'sqlite');
    is($orm->db_map->table_ref('hv')->{row_class}, 'DSLT::GenViewRows::Hv', "An offline ORM generates classes");
};

subtest internal_orm_accessors => sub {
    load(<<'    EOT');
        package DSLT::AccViewRow;
        use parent 'DBIx::QuickORM::Row';
        sub qorm_single_table { 't' }
        sub qorm_accessors    { 1 }

        package DSLT::AccViewORM;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm {
            table t => sub {
                row_class 'DSLT::AccViewRow';
                schema {
                    column id => sub { db_type 'integer'; primary_key };
                    column n  => sub { db_type 'integer' };
                };
            };
            view hv => schema {
                view_sql any => sub { $_[0]->handle('t')->fields(['id', 'n']) }, depends => ['t'];
            };
        };
    EOT

    ok(DSLT::AccViewORM->build_sql(dialect => 'sqlite'), "build_sql() compiles the view through an internal ORM");
    ok(!defined(&DSLT::AccViewRow::n),                   "The internal ORM installs no accessors");

    DSLT::AccViewORM->offline(dialect => 'sqlite');
    ok(defined(&DSLT::AccViewRow::n), "An offline ORM installs them");
};

subtest override_time_zone => sub {
    load('package DSLT::TzORM;   use DBIx::QuickORM::DSL qw/:orm/; orm { override(time_zone => "UTC") };');
    load('package DSLT::TzAlias; use DBIx::QuickORM::DSL qw/:orm/; orm { override(tz => "UTC") };');
    is(DSLT::TzORM->new(dbh => dbh(), tz => 'America/Chicago')->time_zone,          'America/Chicago', "new(tz) beats override(time_zone)");
    is(DSLT::TzAlias->new(dbh => dbh(), time_zone => 'America/Chicago')->time_zone, 'America/Chicago', "new(time_zone) beats override(tz)");
    is(DSLT::TzAlias->new(dbh => dbh(), tz => 'America/Chicago')->time_zone,        'America/Chicago', "new(tz) beats override(tz)");
    is(DSLT::TzAlias->new(dbh => dbh())->time_zone,                                 'UTC',             "override(tz) applies alone");
    like(dies { DSLT::TzORM->new(dbh => dbh(), tz => 'UTC', time_zone => 'UTC') }, qr/Give 'time_zone' or its alias 'tz', not both/, "Both spellings in one set still croak");
};

subtest schema_building => sub {
    load(<<'    EOT');
        package SBU::Orgs;
        use DBIx::QuickORM::DSL ':table';
        table orgs => schema { column 'id' => {db_type => 'integer', primary_key => 1}; column 'name' => sub { db_type 'varchar(20)'; not_null } };
        package SBU::Users;
        use DBIx::QuickORM::DSL ':table';
        table users => schema { column 'id' => {db_type => 'integer', primary_key => 1}; column 'org' => {db_type => 'integer', references => ['orgs', 'id']} };
        package SBU::Plain;
        use DBIx::QuickORM::DSL qw/:table/;
        table 'plain';
        package SBU::ORM;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm { tables [qw/SBU::Users SBU::Orgs SBU::Plain/] };
        package SBU::None;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm { tables ['SBU::Plain'] };
    EOT

    my @sql = SBU::ORM->build_sql(dialect => 'sqlite');
    is(\@sql,                                            [q{CREATE TABLE `orgs` (`id` integer, `name` varchar(20) NOT NULL, PRIMARY KEY (`id`))}, q{CREATE TABLE `users` (`id` integer, `org` integer, PRIMARY KEY (`id`), FOREIGN KEY (`org`) REFERENCES `orgs` (`id`))}], "build_sql() gives the statements in list context, referenced tables first, tables with no schema left out");
    is(scalar(SBU::ORM->build_sql(dialect => 'sqlite')), join('' => map { "$_;\n" } @sql),                                                                                                                                                                                  "and one string in scalar context");
    is(
        scalar(SBU::ORM->build_sql(dialect => 'sqlite', pretty => 1)),
        qq{CREATE TABLE `orgs` (\n    `id`      integer,\n\n    `name`    varchar(20)    NOT NULL,\n\n    PRIMARY KEY (`id`)\n);\n\nCREATE TABLE `users` (\n    `id`     integer,\n\n    `org`    integer,\n\n    PRIMARY KEY (`id`),\n    FOREIGN KEY (`org`) REFERENCES `orgs` (`id`)\n);\n},
        "pretty lays tables out a line per column, a blank line between them"
    );
    is([SBU::ORM->build_sql(dialect => 'mysql', version => '8.0', tables => ['orgs'])], ['CREATE TABLE `orgs` (`id` integer, `name` varchar(20) NOT NULL, PRIMARY KEY (`id`))'], "'tables' limits it");

    my ($file, $line) = (__FILE__, __LINE__ + 1);
    like(dies { SBU::ORM->build_sql() }, qr/^build_sql\(\) needs the 'dialect' to write for at \Q$file\E line $line\.\n\z/, "The dialect is required, and errors name the caller");
    like(dies { SBU::ORM->build_sql(dialect => 'sqlite', bogus  => 1) },        qr/build_sql\(\) got unknown argument\(s\): bogus\. It takes: dialect, pretty, tables, version at/, "Unknown arguments croak");
    like(dies { SBU::ORM->build_sql(dialect => 'sqlite', tables => ['nope']) }, qr/^SBU::ORM defines no schema for the table 'nope'\. It defines a schema for: \w+(?:, \w+)* at/,   "as do unknown tables");
    ($file, $line) = (__FILE__, __LINE__ + 1);
    like(dies { SBU::None->build_sql(dialect => 'sqlite') }, qr/SBU::None has no schema\. Its orm block has no 'schema' block, and no table or view has a 'schema' block or 'schema_sql' at \Q$file\E line $line\.\n\z/, "An ORM with no schema croaks, naming the caller");

    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do('CREATE TABLE plain (id integer primary key)');
    SBU::ORM->build_schema(dbh => $dbh);
    is([sort map { $_->[0] } @{$dbh->selectall_arrayref(q{SELECT name FROM sqlite_master WHERE type = 'table'})}], [qw/orgs plain users/], "build_schema() creates the tables");
    like(dies { SBU::ORM->build_schema(dbh => $dbh, bogus => 1) }, qr/build_schema\(\) takes only a connection form/, "build_schema() takes a connection form only");

    my $off = SBU::ORM->offline(dialect => 'mysql', version => '8.0');
    isa_ok($off->connection, ['DBIx::QuickORM::Connection::Offline'], "offline() gives an ORM over a stand-in connection");
    is([sort keys %{$off->db_map->tables}],       [qw/orgs users/], "over the map the definitions describe");
    is($off->connection->dialect->server_version, 8_000_000,        "for the dialect and version given");
    isa_ok(SBU::ORM->db_map_from_schema(dialect => 'sqlite'), ['DBIx::QuickORM::Map'], "db_map_from_schema() gives that map");
    like(dies { SBU::ORM->offline() },                            qr/offline\(\) needs the 'dialect'/,                              "offline() needs the dialect");
    like(dies { SBU::ORM->offline(dialect => 'sqlite', x => 1) }, qr/got unknown argument\(s\): x\. It takes: dialect, version at/, "and takes only dialect and version");
    like(dies { $off->handle('plain') },                          qr/its table class has no schema/,                                "A table class without a schema is not in the offline map");
    like(dies { SBU::ORM->db_map_from_schema() },                 qr/db_map_from_schema\(\) needs the 'dialect'/,                   "as does db_map_from_schema()");

    my $fresh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $fresh->do('CREATE TABLE plain (id integer primary key)');
    my $orm = SBU::ORM->new(dbh => $fresh, build_schema => 1);
    ok($orm->db_map->table_ref($_), "new(build_schema => 1) builds '$_' before the scan") for qw/orgs users/;

    my $alias = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $alias->do('CREATE TABLE plain (id integer primary key)');
    ok(SBU::ORM->new(dbh => $alias, deploy => 1)->db_map->table_ref('orgs'), "new() still takes 'deploy' as another name for 'build_schema'");

    my $built = 0;
    {
        no warnings 'once';
        @SBU::Dialect::ISA = ('DBIx::QuickORM::Dialect::SQLite');
        my $orig = DBIx::QuickORM::Dialect::SQLite->can('create_table_sql');
        *SBU::Dialect::create_table_sql = sub { $built++; $orig->(@_) };
    }
    my $again = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $again->do('CREATE TABLE plain (id integer primary key)');
    SBU::ORM->new(dbh => $again, build_schema => 1, dialect => 'SBU::Dialect');
    ok($built, "new(build_schema => 1) writes the schema with the dialect given to new()");

    $built = 0;
    my $third = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    SBU::ORM->build_schema(dbh => $third, dialect => 'SBU::Dialect');
    ok($built, "and so does build_schema()");

    $built = 0;
    SBU::ORM->build_sql(dialect => 'SBU::Dialect');
    ok($built, "build_sql() takes a dialect class in place of a name");
    isa_ok(SBU::ORM->offline(dialect => SBU::Dialect->new)->connection->dialect, ['SBU::Dialect'], "and offline() a dialect object");
};

subtest inline => sub {
    load(<<'    EOT');
        package INL::Posts;
        use DBIx::QuickORM::DSL qw/:table/;
        table posts => sub {
            type body => 'JSON';
            schema {
                column 'id'      => sub { db_type 'integer'; primary_key };
                column 'user_id' => sub { db_type 'integer'; references 'users', 'id' };
                column 'body'    => {db_type => 'text'};
            };
        };

        package INL;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm {
            tables ['INL::Posts'];
            table users => sub {
                omit 'bio';
                schema {
                    column 'id'  => sub { db_type 'integer'; primary_key };
                    column 'bio' => {db_type => 'text'};
                };
            };
            table tags => schema { column 'name' => {db_type => 'text'} };
            table 'legacy';
            view active => sub {
                pk 'id';
                schema { view_sql any => 'SELECT id FROM users', depends => ['users'] };
            };
        };

        package INL::Dup;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm {
            tables ['INL::Posts'];
            table 'posts';
        };
    EOT

    is(
        [INL->build_sql(dialect => 'sqlite')],
        [
            q{CREATE TABLE `tags` (`name` text)},
            q{CREATE TABLE `users` (`id` integer, `bio` text, PRIMARY KEY (`id`))},
            q{CREATE TABLE `posts` (`id` integer, `user_id` integer, `body` text, PRIMARY KEY (`id`), FOREIGN KEY (`user_id`) REFERENCES `users` (`id`))},
            q{CREATE VIEW `active` AS SELECT id FROM users},
        ],
        "Tables and views in the orm block build beside those of table classes"
    );

    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do('CREATE TABLE legacy (id integer primary key)');
    my $orm = INL->new(dbh => $dbh, build_schema => 1);
    is($orm->db_map->table_ref('users')->{default_fields},             ['id'],                       "The orm block's per-table settings apply");
    is($orm->db_map->table_ref('active')->{pk},                        ['id'],                       "to views too");
    is($orm->db_map->table_ref('posts')->{fields}->{body}->{orm_type}, 'DBIx::QuickORM::Type::JSON', "beside a table class's");

    like(dies { INL::Dup->new(dbh => $dbh) },                                                                  qr/^Both INL::Dup\/posts and INL::Posts name the table 'posts'/, "A table in the orm block and in a table class croaks");
    like(dies { load('package INL::Twice; use DBIx::QuickORM::DSL qw/:orm/; orm { table "a"; table "a" };') }, qr/^The orm block in INL::Twice defines 'a' twice/,              "and so does one defined twice in the orm block");
    ok(!defined(&{"INL::$_"}), "'$_' is gone with the orm block") for qw/table view omit schema column/;
};

subtest enums => sub {
    load(<<'    EOT');
        package SBN::ORM;
        use DBIx::QuickORM::DSL qw/:orm enum/;
        enum mood   => [qw/happy sad/];
        enum unused => [qw/x/];
        orm { tables [qw/SBN::People SBN::Pets SBN::Things/] };
        package SBN::ORM::Enums;
        use DBIx::QuickORM::DSL qw/enum/;
        enum size => [qw/s m l/];
        package SBN::People;
        use DBIx::QuickORM::DSL ':table';
        table people => schema {
            column 'id'   => {db_type => 'integer', primary_key => 1};
            column 'mood' => sub { enum 'mood'; not_null; default 'happy' };
            column 'lvl'  => sub { enum [qw/low high/] };
            column 'kind' => {enum => [qw/a b/]};
        };
        package SBN::Pets;
        use DBIx::QuickORM::DSL ':table';
        table pets => schema {
            column 'id'    => {db_type => 'integer', primary_key => 1};
            column 'size'  => sub { enum 'size' };
            column 'owner' => sub { db_type 'integer'; references 'people', 'id' };
        };
        package SBN::Things;
        use DBIx::QuickORM::DSL ':table';
        table things => schema { column 'id' => {db_type => 'integer', primary_key => 1} };
    EOT

    my @named = (q{CREATE TYPE "mood" AS ENUM ('happy', 'sad')}, q{CREATE TYPE "size" AS ENUM ('s', 'm', 'l')});
    is(
        [SBN::ORM->build_sql(dialect => 'postgresql')],
        [
            @named,
            q{CREATE TYPE "people_enum_1" AS ENUM ('low', 'high')},
            q{CREATE TYPE "people_enum_2" AS ENUM ('a', 'b')},
            q{CREATE TABLE "people" ("id" integer, "mood" "mood" DEFAULT 'happy' NOT NULL, "lvl" "people_enum_1", "kind" "people_enum_2", PRIMARY KEY ("id"))},
            q{CREATE TABLE "things" ("id" integer, PRIMARY KEY ("id"))},
            q{CREATE TABLE "pets" ("id" integer, "size" "size", "owner" integer, PRIMARY KEY ("id"), FOREIGN KEY ("owner") REFERENCES "people" ("id"))},
        ],
        "On PostgreSQL the named enums the tables use come first, and each one-off enum, named for its table, right before it"
    );
    is(
        [SBN::ORM->build_sql(dialect => 'postgresql', tables => ['pets'])],
        [q{CREATE TYPE "size" AS ENUM ('s', 'm', 'l')}, q{CREATE TABLE "pets" ("id" integer, "size" "size", "owner" integer, PRIMARY KEY ("id"), FOREIGN KEY ("owner") REFERENCES "people" ("id"))}],
        "'tables' keeps the named enums those tables use"
    );
    is(
        [SBN::ORM->build_sql(dialect => 'sqlite', tables => ['people'])],
        [q{CREATE TABLE `people` (`id` integer, `mood` text DEFAULT 'happy' NOT NULL, `lvl` text, `kind` text, PRIMARY KEY (`id`), CHECK (`mood` IN ('happy', 'sad')), CHECK (`lvl` IN ('low', 'high')), CHECK (`kind` IN ('a', 'b')))}],
        "SQLite writes enums as text with a check"
    );
    is(
        [SBN::ORM->build_sql(dialect => 'mysql', tables => ['people'])],
        [q{CREATE TABLE `people` (`id` integer, `mood` ENUM('happy', 'sad') DEFAULT 'happy' NOT NULL, `lvl` ENUM('low', 'high'), `kind` ENUM('a', 'b'), PRIMARY KEY (`id`))}],
        "and MySQL into the column"
    );

    is([SBN::ORM->enum_sql(dialect => 'postgresql')],       \@named,                            "enum_sql() gives the named enums the columns use");
    is(scalar(SBN::ORM->enum_sql(dialect => 'postgresql')), join('' => map { "$_;\n" } @named), "as one string in scalar context");
    is([SBN::ORM->enum_sql(dialect => 'duckdb')],           \@named,                            "on DuckDB too");
    is([SBN::ORM->enum_sql(dialect => $_)],                 [],                                 "and none on $_") for qw/sqlite mysql mariadb/;
    is(scalar(SBN::ORM->enum_sql(dialect => 'sqlite')),     '',                                 "an empty string in scalar context");
    like(dies { SBN::ORM->enum_sql() },                                     qr/^enum_sql\(\) needs the 'dialect' to write for/,                                  "enum_sql() needs the dialect");
    like(dies { SBN::ORM->enum_sql(dialect => 'sqlite', tables => ['x']) }, qr/^enum_sql\(\) got unknown argument\(s\): tables\. It takes: dialect, version at/, "and takes only dialect and version");

    load(<<'    EOT');
        package SBN::Unknown::T;
        use DBIx::QuickORM::DSL ':table';
        table unk => schema { column 'c' => sub { enum 'nope' } };
        package SBN::Unknown;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm { tables ['SBN::Unknown::T'] };
    EOT
    like(dies { SBN::Unknown->build_sql(dialect => 'postgresql') }, qr/^The column 'c' of the table 'unk' uses the enum 'nope', but SBN::Unknown has no enum of that name\. Define it in the orm block of SBN::Unknown/, "An enum nothing defines croaks at build");

    load(<<'    EOT');
        package SBN::Other::T;
        use DBIx::QuickORM::DSL ':table';
        table oth => schema { column 'c' => sub { enum 'SBN::ORM', 'mood' } };
        package SBN::Other;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm { tables ['SBN::Other::T'] };
    EOT
    is([SBN::Other->build_sql(dialect => 'postgresql')], [$named[0], q{CREATE TABLE "oth" ("c" "mood")}], "A column may use another ORM class's enum by namespace");

    # The enum is defined before its ORM class exists, so it waits until a build looks for it.
    load(<<'    EOT');
        package SBN::Late::Enums;
        use DBIx::QuickORM::DSL qw/enum/;
        enum phase => [qw/new old/];
        package SBN::Late::T;
        use DBIx::QuickORM::DSL ':table';
        table late => schema { column 'p' => sub { enum 'phase' } };
    EOT
    load(<<'    EOT');
        package SBN::Lost::Enums;
        use DBIx::QuickORM::DSL qw/enum/;
        enum gone => [qw/a/];
    EOT
    load('package SBN::Late; use DBIx::QuickORM::DSL qw/:orm/; orm { tables ["SBN::Late::T"] };');
    like(dies { SBN::Late->build_sql(dialect => 'postgresql') }, qr/^The enum 'gone' at \(eval \d+\)\S* line \d+ belongs to no ORM class, because neither SBN::Lost::Enums nor a package above it in its name is an ORM class/, "A waiting enum with no ORM class croaks at build");
    load('package SBN::Lost; use DBIx::QuickORM::DSL qw/:orm/; orm { };');
    is([SBN::Late->build_sql(dialect => 'postgresql')], [q{CREATE TYPE "phase" AS ENUM ('new', 'old')}, q{CREATE TABLE "late" ("p" "phase")}], "Waiting enums are placed with their ORM class at build");
};

subtest mariadb_10_6 => sub {
    load(<<'    EOT');
        package SBM::Feelings;
        use DBIx::QuickORM::DSL ':table';
        table feelings => schema {
            column 'id'    => sub { db_type 'integer'; primary_key };
            column 'mood'  => sub { enum 'mood'; not_null };
            column 'level' => sub { enum [qw/low high/] };
            column 'token' => sub { type 'UUID' };
            column 'note'  => {db_type => 'varchar(20)', default => "it's"};
        };
        package SBM::ORM;
        use DBIx::QuickORM::DSL qw/:orm enum/;
        enum mood => [qw/happy sad/];
        orm { tables ['SBM::Feelings'] };
    EOT

    for my $pretty (0, 1) {
        my $mysql = SBM::ORM->build_sql(dialect => 'mysql',   pretty  => $pretty);
        my $old   = SBM::ORM->build_sql(dialect => 'mariadb', version => '10.6', pretty => $pretty);
        my $new   = SBM::ORM->build_sql(dialect => 'mariadb', pretty  => $pretty);

        like($mysql, qr/`token`\s+binary\(16\)/, "MySQL has no uuid type" . ($pretty ? ", pretty" : ""));
        is($old, $mysql, "MariaDB 10.6, which has none either, writes exactly what MySQL gets" . ($pretty ? ", pretty" : ""));
        like($new, qr/`token`\s+uuid\b/, "The newest MariaDB has uuid" . ($pretty ? ", pretty" : ""));
        is($new =~ s/\buuid\b/binary(16)/r =~ s/[ ]+/ /gr, $mysql =~ s/[ ]+/ /gr, "and otherwise writes what MySQL gets" . ($pretty ? ", pretty" : ""));
    }
};

subtest elective => sub {
    load(<<'    EOT');
        package SBE::Gone;
        use DBIx::QuickORM::DSL qw/:table/;
        table gone => sub { elective; omit 'x' };
        package SBE::Other;
        use DBIx::QuickORM::DSL qw/:table/;
        table 'other';
        package SBE::ORM;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm { tables [qw/SBE::Gone SBE::Other/]; override(elective => ['other']) };
        package SBE::Strict;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm { tables ['SBE::Other'] };
        package SBE::NotAList;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm { tables ['SBE::Other']; override(elective => 'other') };
        package SBE::Skip;
        use DBIx::QuickORM::DSL ':table';
        table skip => sub { schema_sql postgresql => 'CREATE TABLE skip (a int)', sqlite => undef; };
        package SBE::SkipORM;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm { tables ['SBE::Skip'] };
        package SBE::Base;
        use DBIx::QuickORM::DSL ':table';
        table base => schema { column 'id' => {db_type => 'integer'} };
        package SBE::SkipView;
        use DBIx::QuickORM::DSL ':view';
        view skip_view => schema { view_sql postgresql => 'SELECT id FROM base', any => undef, depends => ['base'] };
        package SBE::SkipViewORM;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm { tables [qw/SBE::Base SBE::SkipView/] };
    EOT

    my $orm = SBE::ORM->new(dbh => dbh());
    ok($orm, "Elective tables the database lacks are left out, from the table block and override alike");
    like(dies { $orm->handle('gone') }, qr/it is elective, and this database does not have it/, "A handle on one says so");
    ok(SBE::ORM->new(dbh => dbh()), "The override's elective list is not used up by the first new()");
    like(dies { SBE::Strict->new(dbh => dbh()) }, qr/SBE::Other names the table 'other', which is not in the database map\. Create it in the database, or mark it 'elective'/, "Without elective the claim croaks");
    ok(SBE::Strict->new(dbh => dbh(), elective => ['other']), "and elective in new() allows it");
    like(dies { SBE::Strict->new(dbh => dbh(), elective => $_) }, qr/^'elective' must be an arrayref of table names at \Q$0\E line /, "new() refuses an elective value that is not an arrayref") for 'other', {other => 1};
    like(dies { SBE::NotAList->new(dbh => dbh()) },               qr/^'elective' must be an arrayref of table names/,                 "and so it does for one in the override");

    like(dies { SBE::SkipORM->build_sql(dialect => 'sqlite') },     qr/SBE::Skip has no SQL for a database \(sqlite => undef\), so its table or view is not created there\. Mark it 'elective'/,  "An undef entry needs elective");
    like(dies { SBE::SkipViewORM->build_sql(dialect => 'sqlite') }, qr/SBE::SkipView has no SQL for a database \(any => undef\), so its table or view is not created there\. Mark it 'elective'/, "and so does a view's undef query");
};

subtest connect_later => sub {
    my $file = File::Temp->new(SUFFIX => '.sqlite', EXLOCK => 0);
    my $dsn  = "dbi:SQLite:dbname=$file";
    my $db   = DBI->connect($dsn, '', '', {RaiseError => 1});
    $db->do($_) for map { s/^CREATE TABLE/CREATE TABLE IF NOT EXISTS/r } @{dbh()->selectcol_arrayref("SELECT sql FROM sqlite_master WHERE type = 'table'")};

    my $orm = DBIx::QuickORM::Test::ORM->new(credentials => {dsn => $dsn}, connect_to => undef);
    is($orm->connected_to, undef, "An ORM class waits with connect_to => undef");
    $orm->connect;
    is($orm->db_map->table_ref('users')->{row_class}, $USERS, "and connect() sets up the class's map");

    my $clone = $orm->clone;
    isa_ok($clone, ['DBIx::QuickORM::Test::ORM'], "clone() keeps the class");
    $clone->connect;
    is($clone->db_map->table_ref('users')->{row_class},      $USERS,                      "a clone has the class's map");
    is($clone->db_map->table_ref('users')->{default_fields}, [qw/id name org_ref prefs/], "with its spec merged once");

    my $lists = sub {
        my $map = $_[0]->connect->db_map;
        [$_[0]->read_back, map { $map->table_ref($_)->{read_back} } qw/orgs users/];
    };
    my $rb = DBIx::QuickORM::Test::ORM->new(credentials => {dsn => $dsn}, read_back => {users => 'txn'});
    is([@{$lists->($rb->clone->clone)}[1, 2]], [undef, 'txn'], "A clone of a clone keeps the original's read_back");

    my $typed  = DBIx::QuickORM::Test::ORM->new(credentials => {dsn => $dsn}, types => {orgs => {name => 'JSON'}});
    my $typed2 = $typed->clone->connect;
    is(
        [map { $typed2->db_map->field(@$_)->{orm_type} } [orgs => 'name'], [users => 'prefs']],
        [('DBIx::QuickORM::Type::JSON') x 2],
        "A clone's types are the original's and the class's",
    );

    like(dies { $orm->clone($_ => 1) }, qr/^clone\(\) takes only 'connect_to' and 'rescan', not '$_'/, "clone() refuses $_") for qw/build_schema read_back credentials types/;

    load('package DSLT::BuildRun; use DBIx::QuickORM::DSL qw/:table/; table run => schema { column id => {db_type => "integer", primary_key => 1} };');
    load('package DSLT::BuildORM; use DBIx::QuickORM::DSL qw/:orm/; orm { tables ["DSLT::BuildRun"] };');
    my $empty = File::Temp->new(SUFFIX => '.sqlite', EXLOCK => 0);
    my $build = DSLT::BuildORM->new(credentials => {dsn => "dbi:SQLite:dbname=$empty"}, build_schema => 1, connect_to => undef);
    like(dies { $build->clone->connect }, qr/^DSLT::BuildRun names the table 'run', which is not in the database map/, "a clone never builds the schema");
    $build->connect;
    my $built = $build->clone;
    $built->connect;
    is($built->handle('run')->count, 0, "a clone made after the original built it finds the table");

    for my $dialect (qw/sqlite duckdb/) {
        my $offline = DSLT::BuildORM->offline(dialect => $dialect);
        isa_ok($offline->clone->connection, ['DBIx::QuickORM::Connection::Offline'], "An offline $dialect ORM clones offline");
    }

    load('package DSLT::OffRun; use DBIx::QuickORM::DSL qw/:table/; table run => schema { column id => {db_type => "integer", primary_key => 1}; column note => {db_type => "varchar(20)"} };');
    load('package DSLT::OffORM; use DBIx::QuickORM::DSL qw/:orm/; orm { tables ["DSLT::OffRun"] };');
    my $off   = DSLT::OffORM->offline(dialect => 'postgresql');
    my $state = sub { my $map = $_[0]->db_map; my $t = $map->table_ref('run'); [$t->{row_class}, $t->{read_back}, $t->{default_fields}, $map->field(run => 'note')->{orm_type}] };
    my $was   = $state->($off);
    is($state->($off->clone), $was, "An offline clone has the original's settings");
};

subtest croaks => sub {
    load('package DSLT::OrgsA; use DBIx::QuickORM::DSL qw/:table/; table "orgs";');
    load('package DSLT::OrgsB; use DBIx::QuickORM::DSL qw/:table/; table "orgs";');
    load('package DSLT::Nope;  use DBIx::QuickORM::DSL qw/:table/; table "nope";');
    load('package DSLT::Dup;     use DBIx::QuickORM::DSL qw/:orm/; orm { tables [qw/DSLT::OrgsA DSLT::OrgsB/] };');
    load('package DSLT::Missing; use DBIx::QuickORM::DSL qw/:orm/; orm { tables ["DSLT::Nope"] };');
    load('package DSLT::NoSpec;  use DBIx::QuickORM::DSL qw/:orm/; orm { tables ["DBIx::QuickORM::Test::Row"] };');
    load('package DSLT::BadTbl;  use DBIx::QuickORM::DSL qw/:orm/; orm { tables {} };');
    load('package DSLT::NoFile;  use DBIx::QuickORM::DSL qw/:orm/; orm { tables ["No::Such::TableClass"] };');
    load('package DSLT::Unknown; use DBIx::QuickORM::DSL qw/:orm/; orm { override(bogus => 1) };');

    like(dies { DSLT::Dup->new(dbh => dbh()) },     qr/^Both DSLT::OrgsA and DSLT::OrgsB name the table 'orgs'/,                    "Two classes claiming one table croak");
    like(dies { DSLT::Missing->new(dbh => dbh()) }, qr/^DSLT::Nope names the table 'nope', which is not in the database map/,       "A table class for a table the database lacks croaks");
    like(dies { DSLT::NoSpec->new(dbh => dbh()) },  qr/^'tables' lists DBIx::QuickORM::Test::Row, which declares no table or view/, "A listed class without a table block croaks");
    like(dies { DSLT::BadTbl->new(dbh => dbh()) },  qr/^'tables' must be a namespace or an arrayref of class names/,                "'tables' of another shape croaks");
    like(dies { DSLT::NoFile->new(dbh => dbh()) },  qr/^'tables' lists No::Such::TableClass, which could not be loaded/,            "A listed class that cannot be loaded croaks");
    like(dies { DSLT::Unknown->new(dbh => dbh()) }, qr/^Unknown argument\(s\) to new\(\): bogus/,                                   "new() checks what override() gave");
    like(dies { DSLT::Unknown->new(dbh()) },        qr/^new\(\) takes name => value pairs or one hashref/,                          "An odd list of arguments croaks");
    my $quiet = dbh();
    $quiet->{RaiseError} = 0;
    my ($file, $line) = (__FILE__, __LINE__ + 1);
    like(dies { DBIx::QuickORM::Test::ORM->new(dbh => $quiet) }, qr/^The database handle must have RaiseError on at .*\n    \(from DBIx::QuickORM::Test::ORM->new\(\) at \Q$file\E line $line\)\n\z/, "An ORM class's new() adds its caller's line too");

    like(dies { DSLT::Missing->new(dbh => dbh(), connect_to => undef)->connect }, qr/^DSLT::Nope names the table 'nope', which is not in the database map/, "The table check waits for connect()");

    load('package DSLT::Sub; our @ISA = ("DBIx::QuickORM::Test::ORM");');
    like(dies { DSLT::Sub->new(dbh => dbh()) }, qr/^DSLT::Sub has no orm block of its own\. A class does not inherit the orm block of its parent class/, "A subclass without its own orm block croaks");
};

done_testing;
