# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use File::Temp qw/tempdir/;
use DBIx::QuickORM;
use DBIx::QuickORM::DSL();
use DBIx::QuickORM::Process::BuildSchema;

# The column_types argument and DSL keyword, where they apply, and how each field gets its type.

{
    # A type with a common name of its own, and a column type for every dialect.
    package QTM::Type;
    use Role::Tiny::With qw/with/;
    sub inflate     { $_[1] }
    sub deflate     { $_[1] }
    sub db_type_map { {claims => ['qtm_none'], common_names => ['ip_address'], dialects => {any => 'inet'}, db_types => ['text']} }
    with 'DBIx::QuickORM::Role::Type';

    package QTM::Cost;
    use Role::Tiny::With qw/with/;
    sub inflate     { $_[1] }
    sub deflate     { $_[1] }
    sub db_type_map { {common_names => ['decimal']} }
    with 'DBIx::QuickORM::Role::Type';

    # A type class outside the role, with no type_info().
    package QTM::Plain;
    sub inflate                         { $_[1] }
    sub deflate                         { $_[1] }
    sub inflated_is_immutable_for_cache { 1 }
    sub TO_JSON                         { $_[-1] }
}

sub orm    { bless {@_}, 'DBIx::QuickORM' }
sub memory { DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1}) }

my $dir     = tempdir(CLEANUP => 1);
my $connect = sub { DBI->connect("dbi:SQLite:dbname=$dir/test.db", '', '', {RaiseError => 1, AutoCommit => 1}) };
$connect->()->do('CREATE TABLE flags (id integer primary key, on_off boolean, small tinyint(1))');

subtest validation => sub {
    ok(lives { orm(column_types => {})->_check_args },                                                                 "An empty column_types is valid");
    ok(lives { orm(column_types => {text => 'citext', json => {postgresql => 'jsonb'}, uuid => undef})->_check_args }, "and so are column types, alone or by dialect key, and undef");

    my $shape = qr/^'column_types' must be a hashref of common name => column type, common name => \{dialect key => column type\}, or common name => undef/;
    like(dies { orm(column_types => [])->_check_args },           $shape, "An arrayref croaks");
    like(dies { orm(column_types => {text => ''})->_check_args }, $shape, "and so does an empty column type");
    like(
        dies {
            orm(column_types => {text => sub { 'x' }})->_check_args
        },
        $shape,
        "and a code reference"
    );
    like(dies { orm(column_types => {text => {any => undef}})->_check_args }, $shape, "and an undefined one by dialect key");
    like(dies { orm(column_types => {''   => 'text'})->_check_args },         $shape, "and an empty name");

    my $acme = 'DBIx::QuickORM::Test::Dialect::Acme';
    like(
        dies { orm(column_types => {text => {acme => 'acme_text'}})->_check_args },
        qr/^'column_types' for 'text' got 'acme', which is not a dialect key \(any, .*\)\. If it is the key of a dialect of your own, load that dialect's module first/,
        "A key of a dialect not loaded yet croaks"
    );
    ok(lives { DBIx::QuickORM->new(connect => $connect, dialect => $acme, column_types => {text => {acme => 'acme_text'}}) }, "and is accepted once the dialect given by class name registers it");

    eval "package QTM::BadKey; use DBIx::QuickORM::DSL qw/:orm/; orm { column_types text => {nosuch => 'x'}; table t => schema { column id => sub { db_type 'integer'; primary_key } } }; 1" or die $@;
    my $bad = qr/'column_types' for 'text' got 'nosuch', which is not a dialect key/;
    like(dies { QTM::BadKey->build_sql(dialect => 'sqlite') }, $bad, "The class methods of an ORM class check column_types too");
    like(dies { QTM::BadKey->offline(dialect => 'sqlite') },   $bad, "including offline()");
};

subtest boolean_claims => sub {
    my $orm = DBIx::QuickORM->new(connect => $connect);
    is($orm->db_map->field(flags => 'on_off')->{orm_type}, 'DBIx::QuickORM::Type::Boolean', "Boolean claims a boolean column");
    is($orm->db_map->field(flags => 'small')->{orm_type},  undef,                           "but not tinyint(1) on SQLite");
    is($orm->column_types, undef, "column_types() is undef when not given");

    my $changed = DBIx::QuickORM->new(connect => $connect, column_types => {boolean => 'tinyint(1)', uuid => 'boolean'});
    is($changed->db_map->field(flags => 'small')->{orm_type},  undef,                           "column_types does not make it claim another column type");
    is($changed->db_map->field(flags => 'on_off')->{orm_type}, 'DBIx::QuickORM::Type::Boolean', "or give a claimed one to another type");
};

subtest declared_types => sub {
    eval <<'    EOT' or die $@;
        package QTM::Declared;
        use DBIx::QuickORM::DSL qw/:orm/;
        our $RUNS = 0;
        orm {
            column_types boolean => 'integer', uuid => 'text';
            table docs => schema {
                $RUNS++;
                column id    => sub { db_type 'integer'; primary_key };
                column ok    => sub { type 'Boolean' };
                column token => sub { type 'UUID' };
                column n     => sub { db_type 'integer' };
                column later => sub { type 'Boolean' };
            };
        };
        1;
    EOT
    my $B    = 'DBIx::QuickORM::Type::Boolean';
    my $memo = sub { DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1}) };

    my $dbh = $memo->();
    my $orm = QTM::Declared->new(dbh => $dbh, build_schema => 1);
    my $row = $orm->insert(docs => {id => 1, ok => !!0, n => 7});
    is([$dbh->selectrow_array('SELECT typeof(ok), ok, n FROM docs')], ['integer', 0, 7], "A declared Boolean column stores 0 for false, whatever its column type");
    is($orm->db_map->field(docs => 'token')->{orm_type}, 'DBIx::QuickORM::Type::UUID', "A declared UUID column keeps its type too");
    is($orm->db_map->field(docs => 'n')->{orm_type},     undef,                        "and other columns of the same column type get none");

    is(QTM::Declared->offline(dialect => 'sqlite')->db_map->field(docs => 'ok')->{orm_type}, $B, "The type is there offline");

    $dbh = $memo->();
    $dbh->do('CREATE TABLE docs (id INTEGER PRIMARY KEY, ok INTEGER, token TEXT, n INTEGER)');
    my $live = QTM::Declared->new(dbh => $dbh, types => {docs => {token => undef}});
    is($live->db_map->field(docs => 'ok')->{orm_type},    $B,    "and on a database that already has the table, even one missing a declared column");
    is($live->db_map->field(docs => 'token')->{orm_type}, undef, "An entry in types wins");
    {
        no warnings 'once';
        is($QTM::Declared::RUNS, 1, "The schema block runs once");
    }

    my $given = QTM::Declared->new(dbh => $dbh, types => {docs => {ok => 'JSON'}})->db_map;
    is(QTM::Declared->new(dbh => $dbh, db_map => $given)->db_map->field(docs => 'ok')->{orm_type}, 'DBIx::QuickORM::Type::JSON', "A map given to new() keeps its types");
    is(QTM::Declared->new(dbh => $dbh, db_map => $given, autotype => ['UUID'])->db_map->field(docs => 'ok')->{orm_type}, $B, "unless new() asks for autotyping");

    ok(lives { QTM::Declared->new(dbh => $memo->(), elective => ['docs']) }, "An absent elective table is skipped");

    eval "package QTM::DbType; use DBIx::QuickORM::DSL qw/:orm/; orm { table docs => schema { column n => sub { type 'integer' } } }; 1" or die $@;
    like(
        dies { QTM::DbType->new(dbh => $dbh) },
        qr/^'type' takes a class .* The column 'n' of the table 'docs' has the type 'integer', which could not be loaded/,
        "The error for a type of the database in 'type' names the column and the table, although the database has the table already",
    );
};

subtest temp_tables => sub {
    my $orm = DBIx::QuickORM->new(connect => $connect, append_autotype => ['+QTM::Type'], column_types => {text => 'arg_text', json => undef});
    $orm->temp_table(sub {
        my ($table) = @_;
        $table->add_column(ip   => {type    => '+QTM::Type'});
        $table->add_column(note => {type    => '+QTM::Plain', db_type => 'varchar(9)'});
        $table->add_column(doc  => {type    => 'JSON'});
        $table->add_column(uuid => {db_type => 'uuid'});
        $table->add_column(raw  => {type    => '+QTM::Plain', db_type => 'uuid'});
    });
    my ($name, $sql) = $orm->connection->dbh->selectrow_array(q{SELECT name, sql FROM sqlite_temp_master WHERE type = 'table'});
    like($sql, qr/`ip` inet/,           "A temporary table column gets the column type that its type names");
    like($sql, qr/`note` varchar\(9\)/, "A db_type of its own wins");
    like($sql, qr/`doc` arg_text/,      "column_types skips json, and changes text");

    my %got = map { $_ => $orm->db_map->field($name => $_)->{orm_type} } qw/ip doc uuid raw/;
    is(\%got, {ip => 'QTM::Type', doc => 'DBIx::QuickORM::Type::JSON', uuid => 'DBIx::QuickORM::Type::UUID', raw => 'QTM::Plain'}, "A declared type is the field's type, and autotype gives the others one");

    my $no_map = dies {
        $orm->temp_table(sub { $_[0]->add_column(x => {type => '+QTM::Plain'}) })
    };
    like($no_map, qr/^The column 'x' of the temporary table '\w+' has no type for SQLite, and QTM::Plain does not compose DBIx::QuickORM::Role::Type/, "A type without the role needs a db_type");
};

subtest absent_elective => sub {
    my $tries = 0;
    my %args  = (
        connect        => $connect,
        connect_to     => undef,
        elective       => ['gone'],
        types          => {gone => {x => '+QTM::Plain'}},
        omit           => {gone => ['x']},
        pks            => {gone => ['x']},
        fks            => {gone => {gone => [{x => 'x'}]}},
        default_fields => {gone => ['x']},
        row_classes    => {gone => 'QTM::GoneRow'},
        read_back      => {gone => 'off'},
    );
    my $orm = DBIx::QuickORM->new(%args, _check_map => sub { die "check failed\n" unless $tries++ });
    like(dies { $orm->connect }, qr/^check failed/, "A first connect that fails with arguments for an absent elective table");
    is(
        [$orm->types, $orm->omit, $orm->pks, $orm->fks, $orm->default_fields, $orm->row_classes, $orm->{read_back_tables}],
        [@args{qw/types omit pks fks default_fields row_classes read_back/}],
        "leaves them as given",
    );
    ok(lives { $orm->connect }, "and the next connect works");
    is([$orm->types, $orm->omit, $orm->row_classes], [@args{qw/types omit row_classes/}], "which leaves them as given too");
};

subtest dsl => sub {
    eval "package QTM::ORM; use DBIx::QuickORM::DSL qw/:orm/; orm { column_types text => 'citext', json => {postgresql => 'json'}, uuid => 'char(36)' }; 1" or die $@;
    my %block = (text => 'citext', json => {postgresql => 'json'}, uuid => 'char(36)');
    is(DBIx::QuickORM::DSL->orm_spec('QTM::ORM'),        {column_types => \%block}, "column_types in an orm block sets its spec");
    is(QTM::ORM->new(connect => $connect)->column_types, \%block,                   "and reaches the ORM");

    my $orm = QTM::ORM->new(connect => $connect, column_types => {json => 'text', uuid => undef});
    is($orm->column_types, {text => 'citext', json => 'text', uuid => undef}, "A name given to new() replaces that name of the block, undef included");

    my $copy = QTM::ORM->new(connect => $connect, column_types => {json => undef})->clone;
    $copy->connect;
    $copy->temp_table(sub {
        $_[0]->add_column(doc => {type => 'JSON'});
        $_[0]->add_column(id  => {type => 'UUID'});
    });
    my ($sql) = $copy->connection->dbh->selectrow_array(q{SELECT sql FROM sqlite_temp_master WHERE type = 'table'});
    like($sql, qr/`doc` citext, `id` char\(36\)/, "A clone writes the merged column types");

    my $err = dies { eval "package QTM::Table2; use DBIx::QuickORM::DSL qw/:orm/; orm { table t => sub { column_types text => 'x' } }; 1" or die $@ };
    like($err, qr/'column_types' can only be used inside 'orm'/, "column_types croaks in a table sub");
    $err = dies { eval "package QTM::Odd; use DBIx::QuickORM::DSL qw/:orm/; orm { column_types 'text' }; 1" or die $@ };
    like($err, qr/'column_types' takes common name => column type pairs/, "and on an odd list");
};

subtest schema_building => sub {
    my $ok = eval <<'    EOT';
        package QTM::Build;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm {
            column_types decimal => 'numeric(20,6)';
            table hosts => schema {
                column id   => sub { db_type 'integer'; primary_key };
                column ip   => sub { type '+QTM::Type' };
                column cost => sub { type '+QTM::Cost' };
                column note => sub { type 'JSON' };
            };
            view costs => schema {
                view_sql any => sub { $_[0]->handle('hosts')->fields(['id', 'cost']) }, depends => ['hosts'];
            };
        };
        1;
    EOT
    die $@ unless $ok;

    my $sql = QTM::Build->build_sql(dialect => 'postgresql');
    like($sql, qr/"ip" inet/,              "A type's own column type reaches build_sql()");
    like($sql, qr/"cost" numeric\(20,6\)/, "and so does the orm block's column_types");
    like($sql, qr/"note" jsonb/,           "and the dialect's column types");

    my $offline = QTM::Build->offline(dialect => 'sqlite');
    is([map { $offline->db_map->field($_ => 'cost')->{db_type} } qw/hosts costs/],             [('numeric(20,6)') x 2], "offline() gives the same column type, in a view too");
    is(QTM::Build->db_map_from_schema(dialect => 'sqlite')->field(hosts => 'cost')->{db_type}, 'numeric(20,6)',         "and so does db_map_from_schema()");
    is($offline->clone->db_map->field(hosts => 'cost')->{db_type},                             'numeric(20,6)',         "and an offline clone");

    my $created = sub { ($_[0]->selectrow_array(q{SELECT sql FROM sqlite_master WHERE name = 'hosts'}))[0] };
    my $orm     = QTM::Build->new(connect => \&memory, build_schema => 1, column_types => {json => 'new_json'});
    like($created->($orm->connection->dbh), qr/`cost` numeric\(20,6\).*`note` new_json/s, "build_schema uses the block's column types, and those given to new()");

    my $dbh = memory();
    QTM::Build->build_schema(dbh => $dbh);
    like($created->($dbh), qr/`cost` numeric\(20,6\)/, "and the class method build_schema() uses the block's");

    my $build      = DBIx::QuickORM::Process::BuildSchema->new(dialect => DBIx::QuickORM::Dialect->for_name('mysql'), tables => [DBIx::QuickORM::DSL->table_schema('QTM::Build/hosts')]);
    my $statements = join "\n" => $build->statements;
    like($statements, qr/`note` json/, "Without column_types, BuildSchema uses the dialect's column types");
    like($statements, qr/`ip` inet/,   "and the type's own");
    is($build->column_types, undef, "column_types() returns what it was given");
};

subtest schema_building_dialect => sub {
    # Loading Acme registers its key, and the earlier validation subtest checks that the key is unknown, so Acme is
    # defined here.
    my $ok = eval <<'    EOT';
        package QTM::FastDialect;
        use parent 'DBIx::QuickORM::Test::Dialect::Acme';

        sub db_type_map {
            my $map = $_[0]->SUPER::db_type_map;
            return {%$map, common_map => {%{$map->{common_map}}, json => 'fast_json'}};
        }

        package QTM::FastBuild;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm {
            table docs => schema {
                column id   => sub { db_type 'integer'; primary_key };
                column body => sub { type 'JSON' };
            };
        };
        1;
    EOT
    die $@ unless $ok;

    my $orm = QTM::FastBuild->new(connect => \&memory, dialect => 'QTM::FastDialect', build_schema => 1);
    my ($create) = $orm->connection->dbh->selectrow_array(q{SELECT sql FROM sqlite_master WHERE name = 'docs'});
    like($create, qr/`body` fast_json/, "build_schema gets the column type from the dialect given to the ORM");
};

done_testing;
