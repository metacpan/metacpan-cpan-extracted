# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM::DSL();

my $DSL = 'DBIx::QuickORM::DSL';

# Compile and run a package from source, as loading its module would.
sub load {
    my ($code) = @_;
    eval "$code\n;1" or die $@;
}

sub has_sub {
    my ($package, $name) = @_;
    no strict 'refs';
    return defined(&{"$package\::$name"}) ? 1 : 0;
}

subtest import => sub {
    load('package DSLT::Import; use DBIx::QuickORM::DSL qw/:table/;');
    ok(has_sub('DSLT::Import',  $_), "'$_' is imported") for qw/table omit default_fields type fk pk row_class elective schema schema_sql view_sql column enum/;
    ok(!has_sub('DSLT::Import', $_), "'$_' is not")      for qw/row orm view parent tables setting schema_header/;

    load('package DSLT::Plain; use DBIx::QuickORM::DSL qw/table omit/;');
    ok(has_sub('DSLT::Plain',  $_), "'$_' is imported by name") for qw/table omit/;
    ok(!has_sub('DSLT::Plain', $_), "'$_' is not")              for qw/default_fields type fk/;

    load('package DSLT::Part; use DBIx::QuickORM::DSL qw/:table !fk/;');
    ok(!has_sub('DSLT::Part', 'fk'), "A tag may leave a keyword out");
    ok(has_sub('DSLT::Part',  'pk'), "keeping the rest");

    load('package DSLT::Kw; use DBIx::QuickORM::DSL qw/:row omit/;');
    ok(has_sub('DSLT::Kw', $_), "'$_' is imported with a keyword of a block not imported") for qw/row parent omit/;

    load('package DSLT::EnumOnly; use DBIx::QuickORM::DSL "enum";');
    ok(has_sub('DSLT::EnumOnly',  'enum'), "A single keyword is imported by name");
    ok(!has_sub('DSLT::EnumOnly', $_),     "and nothing else ('$_')") for qw/schema column db_type orm table/;

    like(dies { load('package DSLT::None; use DBIx::QuickORM::DSL;') },                                             qr/^Name the tags or keywords to import, such as :orm, :table, :view, :row, or :temp/, "Importing nothing croaks");
    like(dies { load('package DSLT::Bad; use DBIx::QuickORM::DSL qw/:nope/;') },                                    qr/does not export the :nope tag/,                                                     "An unknown tag croaks");
    like(dies { load('package DSLT::BadKw; use DBIx::QuickORM::DSL qw/nope/;') },                                   qr/does not export \&nope/,                                                            "and an unknown keyword");
    like(dies { load('package DSLT::Both; use DBIx::QuickORM::DSL qw/:orm :table/;') },                             qr/^DSLT::Both cannot be both an ORM class and a table/,                               "orm with table croaks");
    like(dies { load('package DSLT::Both2; use DBIx::QuickORM::DSL qw/:row/; use DBIx::QuickORM::DSL qw/:orm/;') }, qr/cannot be both an ORM class/,                                                       "even in separate imports");
    like(
        dies { load('package DSLT::Had; sub type { 1 } BEGIN { DBIx::QuickORM::DSL->import(":table") }') },
        qr/^DSLT::Had already has a sub named 'type', which the DSL would replace\. Import the keyword under another name, such as type => \{-as => 'my_type'\} at/,
        "Importing over an existing sub croaks",
    );
};

subtest table => sub {
    load(<<'    EOT');
        package DSLT::Table;
        use DBIx::QuickORM::DSL qw/:table/;
        our @name = ('kept');
        sub upper { uc $_[0] }
        table users => sub {
            omit qw/bio/;
            omit qw/notes/;
            type prefs  => 'JSON';
            type legacy => undef;
            type token  => {class => 'UUID', format => \&DSLT::Table::upper};
            fk orgs     => {org_id => 'id'};
            fk orgs     => {alt_org => 'id'};
            row_class 'My::Row';
        };
    EOT

    is(
        $DSL->table_spec('DSLT::Table'),
        {
            kind      => 'table',
            name      => 'users',
            omit      => [qw/bio notes/],
            types     => {prefs => 'JSON', legacy => undef, token => {class => 'UUID', format => \&DSLT::Table::upper}},
            fks       => {orgs  => [{org_id => 'id'}, {alt_org => 'id'}]},
            row_class => 'My::Row',
        },
        "The block collects new() arguments for its table",
    );
    ok(!has_sub('DSLT::Table', $_), "'$_' is gone once the table is given") for qw/table omit default_fields type fk pk row_class schema schema_sql column/;
    is(do { no warnings 'once'; \@DSLT::Table::name }, ['kept'], "Other slots of a removed name survive");
    is($DSL->orm_spec('DSLT::Table'),                  undef,    "No orm spec");

    load('package DSLT::ViewPK; use DBIx::QuickORM::DSL qw/:table/; table v => sub { pk qw/a b/ };');
    is($DSL->table_spec('DSLT::ViewPK'), {kind => 'table', name => 'v', pks => [qw/a b/]}, "pk gives the view's entry in pks");

    load('package DSLT::Fields; use DBIx::QuickORM::DSL qw/:table/; table t => sub { default_fields qw/a b/ };');
    is($DSL->table_spec('DSLT::Fields'), {kind => 'table', name => 't', default_fields => [qw/a b/]}, "default_fields");

    like(dies { load('package DSLT::NoName; use DBIx::QuickORM::DSL qw/:table/; table sub { omit "x" };') },    qr/^'table' takes a name, then optionally a sub or a schema block/, "A table without a name croaks");
    like(dies { load('package DSLT::BadHow; use DBIx::QuickORM::DSL qw/:table/; table t => {omit => "x"};') },  qr/^'table' takes a name, then optionally a sub or a schema block/, "and so does anything but a sub or a schema block after it");
    like(dies { load('package DSLT::Extra;  use DBIx::QuickORM::DSL qw/:table/; table t => sub { 1 }, "x";') }, qr/^'table' takes a name, then optionally a sub or a schema block/, "or more than one thing");
    like(
        dies { load('package DSLT::Omit; use DBIx::QuickORM::DSL qw/:table/; table t => sub { omit "a"; default_fields "b" };') },
        qr/^The table 't' in DSLT::Omit has both 'omit' and 'default_fields'\. Use one of them/,
        "omit with default_fields croaks",
    );
    like(dies { load('package DSLT::Twice; use DBIx::QuickORM::DSL qw/:table/; table "a"; table "b";') }, qr/^DSLT::Twice already has its 'table'\. A package can have only one at/, "A second table croaks");
};

subtest row => sub {
    load('package DSLT::Row; use DBIx::QuickORM::DSL qw/:row/; row { parent };');
    is(\@DSLT::Row::ISA, ['DBIx::QuickORM::Row'], "parent defaults to DBIx::QuickORM::Row");
    ok(!has_sub('DSLT::Row', $_), "'$_' is gone once the block finishes") for qw/row parent with_role/;
    is($DSL->table_spec('DSLT::Row'), undef, "A row block registers nothing");

    load('package DSLT::Row2; use DBIx::QuickORM::DSL qw/:row/; row { parent "DBIx::QuickORM::Test::Row" };');
    is(\@DSLT::Row2::ISA, ['DBIx::QuickORM::Test::Row'], "parent takes a class, loading it");

    load('package DSLT::InMemoryBase; our @ISA = ("DBIx::QuickORM::Row");');
    load('package DSLT::RowInMemory; use DBIx::QuickORM::DSL qw/:row/; row { parent "DSLT::InMemoryBase" };');
    is(\@DSLT::RowInMemory::ISA, ['DSLT::InMemoryBase'], "parent takes a class already defined with no .pm file");

    load('package DSLT::Row3; use DBIx::QuickORM::DSL qw/:row/; row { parent; parent };');
    is(\@DSLT::Row3::ISA, ['DBIx::QuickORM::Row'], "parent twice adds the class once");

    like(
        dies { load('package DSLT::RowMissing; use DBIx::QuickORM::DSL qw/:row/; row { parent "No::Such::Parent" };') },
        qr{^parent names the class 'No::Such::Parent', which could not be loaded: Can't locate No/Such/Parent\.pm},
        "A parent that cannot be loaded croaks",
    );

    load('package DSLT::Role; use Object::HashBase qw/<orm <table row_data <qorm_table/; use DBIx::QuickORM::DSL qw/:row/; row { with_role };');
    ok(DSLT::Role->DOES('DBIx::QuickORM::Role::Row'), "with_role defaults to DBIx::QuickORM::Role::Row");
    can_ok('DSLT::Role', [qw/field update follow_fk/], "and applies it");
};

subtest combined => sub {
    load(<<'    EOT');
        package DSLT::Combined;
        use DBIx::QuickORM::DSL qw/:table :row/;
        table 'users';
        row { parent };
        sub display_name { 'x' }
    EOT

    is($DSL->table_spec('DSLT::Combined'), {kind => 'table', name => 'users', row_class => 'DSLT::Combined'}, "A table and row package is its table's row class");
    is(DSLT::Combined->can('table'),       DBIx::QuickORM::Row->can('table'),                                 "'table' is the row accessor again once the block is gone");
    ok(!DSLT::Combined->can($_), "no '$_' method left") for qw/row omit type parent column/;

    load('package DSLT::Same; use DBIx::QuickORM::DSL qw/:table :row/; table t => sub { row_class "DSLT::Same" }; row { parent };');
    is($DSL->table_spec('DSLT::Same')->{row_class}, 'DSLT::Same', "row_class may name the package itself");

    load('package DSLT::RowFirst; use DBIx::QuickORM::DSL qw/:table :row/; row { parent }; table "t";');
    is($DSL->table_spec('DSLT::RowFirst')->{row_class}, 'DSLT::RowFirst', "The row block may come first");

    is(DSLT::Combined->qorm_single_table, 'users', "A table class's row class answers its table from qorm_single_table()");
    is(DSLT::RowFirst->qorm_single_table, 't',     "when the row block comes first too");
    load('package DSLT::RoleTable; use DBIx::QuickORM::DSL qw/:table :row/; table "rt"; row { parent; with_role };');
    is(DSLT::RoleTable->qorm_single_table, 'rt',  "and when with_role composed the role's version");
    is(DSLT::Role->qorm_single_table,      undef, "A row class with no table answers undef");

    load('package DSLT::NoRow; use DBIx::QuickORM::DSL qw/:table :row/; table "t";');
    is($DSL->table_spec('DSLT::NoRow'), {kind => 'table', name => 't'}, "Importing :row registers nothing: without a row block the table keeps the default row class");

    load('package DSLT::Later; use DBIx::QuickORM::DSL qw/:table :row/; table "t";');
    is($DSL->table_spec('DSLT::Later'), {kind => 'table', name => 't'}, "Before its row block runs, the package is not the row class");
    load('package DSLT::Later; row { parent };');
    is($DSL->table_spec('DSLT::Later')->{row_class}, 'DSLT::Later', "and becomes it when the row block runs");

    load('package DSLT::NoTable; use DBIx::QuickORM::DSL qw/:table :row/;');
    is($DSL->table_spec('DSLT::NoTable'), undef, "Importing :table registers nothing until the table block runs");

    like(
        dies { load('package DSLT::Other; use DBIx::QuickORM::DSL qw/:table :row/; table t => sub { row_class "My::Row" }; row { parent };') },
        qr/^DSLT::Other is the row class of the table 't', but its 'row_class' is My::Row\. Remove 'row_class' from the table sub at/,
        "row_class naming another class croaks when the row block runs",
    );
    like(
        dies { load('package DSLT::OtherFirst; use DBIx::QuickORM::DSL qw/:table :row/; row { parent }; table t => sub { row_class "My::Row" };') },
        qr/^DSLT::OtherFirst is the row class of the table 't', but its 'row_class' is My::Row\. Remove 'row_class' from the table sub at/,
        "or when the table block runs after it",
    );
    like(dies { load('package DSLT::Undef; use DBIx::QuickORM::DSL qw/:table :row/; table t => sub { row_class undef }; row { parent };') }, qr/'row_class' is undef\. /,                           "and so does undef");
    like(dies { load('package DSLT::Wrong; use DBIx::QuickORM::DSL qw/:table :row/; row { omit "t" };') },                                   qr/^'omit' can only be used inside 'table' or 'view'/, "A keyword in another block croaks");
};

subtest collision => sub {
    my $warnings = warnings {
        like(
            dies { load('package DSLT::CollideName; use DBIx::QuickORM::DSL qw/:table/; table "t"; sub omit { "mine" }') },
            qr/^The DSL keyword 'omit' in DSLT::CollideName, installed as 'omit', was replaced or removed before its 'table' ran/,
            "A sub named like a keyword after the block, with no 'no', croaks",
        );
    };
    like($warnings, [qr/^Subroutine omit redefined/], "after Perl's own warning");

    $warnings = warnings {
        like(
            dies { load('package DSLT::Collide; use DBIx::QuickORM::DSL qw/:table :row/; table "t"; sub type { "row method" }') },
            qr/^The DSL keyword 'type' in DSLT::Collide, installed as 'type', was replaced or removed before its 'table' ran\. Rename the keyword \(e\.g\. type => \{-as => 'my_type'\}\), move any sub named 'type' to another package, or put 'no DBIx::QuickORM::DSL' before that sub/,
            "A row method named like a keyword croaks before the block runs",
        );
    };
    like($warnings, [qr/^Subroutine type redefined/], "after Perl's own warning at compile time");
    is($DSL->table_spec('DSLT::Collide'), undef, "and nothing is registered");
};

subtest orm => sub {
    load(<<'    EOT');
        package DSLT::ORM;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm {
            row_class undef;
            autotype qw/UUID JSON/;
            append_autotype '+My::Type';
            retain_cache 1;
            tables [qw/My::A My::B/];
            override(types => {t => {f => 'JSON'}}, time_zone => 'UTC');
            override(types => {u => {g => undef}});
        };
    EOT

    is(
        $DSL->orm_spec('DSLT::ORM'),
        {
            row_class       => undef,
            autotype        => [qw/UUID JSON/],
            append_autotype => ['+My::Type'],
            retain_cache    => 1,
            tables          => [qw/My::A My::B/],
            override        => {types => {u => {g => undef}}, time_zone => 'UTC'},
        },
        "The block collects new() arguments; a later override() replaces an argument an earlier one gave",
    );
    isa_ok('DSLT::ORM', ['DBIx::QuickORM::ORM'], "The package becomes a DBIx::QuickORM::ORM subclass");
    ok(!has_sub('DSLT::ORM', $_), "'$_' is gone once the block finishes") for qw/orm row_class autotype append_autotype retain_cache tables override/;
    is($DSL->table_spec('DSLT::ORM'), undef, "No table spec");

    load('package DSLT::Writes; use DBIx::QuickORM::DSL qw/:orm/; orm { read_back "full"; table t => sub { read_back "off" } };');
    is($DSL->orm_spec('DSLT::Writes'),     {read_back => 'full'},                                   "read_back in an orm block sets its spec");
    is($DSL->table_spec('DSLT::Writes/t'), {kind      => 'table', name => 't', read_back => 'off'}, "and in a table sub, the table's");
    ok(!has_sub('DSLT::Writes', 'read_back'), "'read_back' is gone once the block finishes");

    load('package DSLT::Off; use DBIx::QuickORM::DSL qw/:orm/; orm { autotype };');
    is($DSL->orm_spec('DSLT::Off'), {autotype => []}, "autotype with no types turns autotyping off");

    like(
        dies { load('package DSLT::Conn; use DBIx::QuickORM::DSL qw/:orm/; orm { override(dbh => 1, credentials => {}, retain_cache => 1) };') },
        qr/^override\(\) cannot take the connection or replica argument\(s\): credentials, dbh/,
        "override() croaks on the connection forms",
    );

    like(
        dies { load('package DSLT::Rep; use DBIx::QuickORM::DSL qw/:orm/; orm { override(pool => [], connect_to => undef, replica_assignment => "rr") };') },
        qr/^override\(\) cannot take the connection or replica argument\(s\): connect_to, pool, replica_assignment/,
        "override() croaks on the pool arguments",
    );
};

subtest unimport => sub {
    load('package DSLT::No; use DBIx::QuickORM::DSL qw/:table :row/; no DBIx::QuickORM::DSL;');
    ok(!has_sub('DSLT::No', $_), "'$_' is gone") for qw/table row omit parent/;

    load('package DSLT::NoTable; use DBIx::QuickORM::DSL qw/:table :row/; no DBIx::QuickORM::DSL qw/:table/;');
    ok(!has_sub('DSLT::NoTable', $_), "'$_' is gone") for qw/table omit type column/;
    ok(has_sub('DSLT::NoTable',  $_), "'$_' stays")   for qw/row parent/;

    load('package DSLT::Early; use DBIx::QuickORM::DSL qw/:table/; table "early"; no DBIx::QuickORM::DSL;');
    is($DSL->table_spec('DSLT::Early'), {kind => 'table', name => 'early'}, "A block compiled before a trailing 'no' still runs");

    my $warnings = warnings {
        like(
            dies { load('package DSLT::Late; use DBIx::QuickORM::DSL qw/:table/; table "t"; sub omit { "mine" }; no DBIx::QuickORM::DSL;') },
            qr/^The DSL keyword 'omit' in DSLT::Late, installed as 'omit', was replaced or removed/,
            "A sub defined before a trailing 'no' replaces the keyword, so the block croaks",
        );
    };
    like($warnings, [qr/^Subroutine omit redefined/], "after Perl's own warning");
    is($DSL->table_spec('DSLT::Late'), undef, "and nothing is registered");

    $warnings = warnings { load('package DSLT::After; use DBIx::QuickORM::DSL qw/:table/; table "after"; no DBIx::QuickORM::DSL; sub omit { "mine" }') };
    is($warnings,                       [],                                 "A sub defined after 'no' lands in a new name, no warning");
    is($DSL->table_spec('DSLT::After'), {kind => 'table', name => 'after'}, "and the block still uses the keyword");
    is(DSLT::After->can('omit')->(),    'mine',                             "while the sub is callable on its own");

    load('package DSLT::NoKw; use DBIx::QuickORM::DSL qw/:table :row/; no DBIx::QuickORM::DSL qw/omit parent/;');
    ok(!has_sub('DSLT::NoKw', $_), "'$_' is gone, named alone") for qw/omit parent/;
    ok(has_sub('DSLT::NoKw',  $_), "'$_' stays")                for qw/table row type/;

    load('package DSLT::NoEnum; use DBIx::QuickORM::DSL qw/:table enum/; no DBIx::QuickORM::DSL "enum";');
    ok(!has_sub('DSLT::NoEnum', 'enum'), "no DBIx::QuickORM::DSL 'enum' removes enum");
    ok(has_sub('DSLT::NoEnum',  $_),     "and leaves '$_'") for qw/table omit/;

    load('package DSLT::NoTemp; use DBIx::QuickORM::DSL ":temp"; no DBIx::QuickORM::DSL ":temp";');
    ok(!has_sub('DSLT::NoTemp', $_), "no DBIx::QuickORM::DSL ':temp' removes '$_'") for qw/column db_type not_null foreign_key add_index enum fill row_class/;

    like(
        dies { load('package DSLT::NoBad; no DBIx::QuickORM::DSL qw/bogus :nope/;') },
        qr/^Unknown tag\(s\) or keyword\(s\): bogus, :nope\. Give :orm, :table, :view, :row, :temp, or keywords/,
        "Anything but a tag or keyword croaks"
    );
};

subtest rename => sub {
    load(<<'    EOT');
        package DSLT::Renamed;
        use DBIx::QuickORM::DSL ':table', type => {-as => 'col_type'}, ':row';
        BEGIN { main::ok(!main::has_sub('DSLT::Renamed', 'type'), "A renamed keyword is not also installed under its own name") }
        table users => sub { col_type prefs => 'JSON' };
        row { parent };
        sub type { 'row method' }
    EOT
    is($DSL->table_spec('DSLT::Renamed'), {kind => 'table', name => 'users', types => {prefs => 'JSON'}, row_class => 'DSLT::Renamed'}, "The renamed keyword works inside the block");
    ok(!has_sub('DSLT::Renamed', 'col_type'), "and is removed once the block finishes");
    is(DSLT::Renamed->type, 'row method', "while a sub of the keyword's own name is left alone");

    load('package DSLT::Prefixed; use DBIx::QuickORM::DSL ":table" => {-prefix => "t_"}; t_table "p";');
    is($DSL->table_spec('DSLT::Prefixed'), {kind => 'table', name => 'p'}, "A prefix renames the whole tag");
    ok(!has_sub('DSLT::Prefixed', $_), "'$_' is gone") for qw/t_table t_omit t_type/;

    like(
        dies { load('package DSLT::RenHad; sub col_type { 1 } BEGIN { DBIx::QuickORM::DSL->import(":table", type => {-as => "col_type"}) }') },
        qr/^DSLT::RenHad already has a sub named 'col_type', which the DSL would replace\. Import the keyword under another name, such as type => \{-as => 'my_type'\} at/,
        "Importing a renamed keyword over an existing sub croaks",
    );

    my $warnings = warnings {
        like(
            dies { load('package DSLT::RenCollide; use DBIx::QuickORM::DSL ":table", type => {-as => "col_type"}; table "t"; sub col_type { 1 }') },
            qr/^The DSL keyword 'type' in DSLT::RenCollide, installed as 'col_type', was replaced or removed before its 'table' ran/,
            "A sub taking over a renamed keyword croaks before the block runs",
        );
    };
    like($warnings, [qr/^Subroutine col_type redefined/], "after Perl's own warning");

    load('package DSLT::RenTrail; use DBIx::QuickORM::DSL ":table", type => {-as => "col_type"}; table t => sub { col_type a => "JSON" }; no DBIx::QuickORM::DSL;');
    is($DSL->table_spec('DSLT::RenTrail'), {kind => 'table', name => 't', types => {a => 'JSON'}}, "A renamed keyword works with a trailing 'no'");

    load(<<'    EOT');
        package DSLT::RenNo;
        use DBIx::QuickORM::DSL ':table', type => {-as => 'col_type'}, ':row';
        no DBIx::QuickORM::DSL ':row';
        BEGIN { main::ok(!main::has_sub('DSLT::RenNo', $_), "'$_' is removed by 'no'") for qw/row parent/ }
        BEGIN { main::ok(main::has_sub('DSLT::RenNo', 'col_type'), "while the table keywords stay") }
        no DBIx::QuickORM::DSL;
        BEGIN { main::ok(!main::has_sub('DSLT::RenNo', 'col_type'), "a bare 'no' removes a renamed keyword too") }
    EOT
};

subtest schema => sub {
    load(<<'    EOT');
        package DSLT::Schema;
        use DBIx::QuickORM::DSL qw/:table/;
        our $RAN = 0;
        table things => schema {
            my $b = shift;
            $RAN++;
            column 'id' => sub { db_type 'integer'; primary_key };
            $b->add_column('n', {db_type => 'integer'});
            unique 'n';
            check \'n > 0';
        };
    EOT
    no warnings 'once';
    is($DSLT::Schema::RAN, 0, "A schema block does not run when its class loads");
    ok(!has_sub('DSLT::Schema', $_), "'$_' is removed once the block is stashed") for qw/schema schema_sql view_sql column db_type type not_null primary_key identity unique default check collate generated references indexed enum foreign_key add_index table_options/;

    my $got = $DSL->table_schema('DSLT::Schema');
    is($got->{name},                                    'things',             "table_schema() names the table from the table block");
    is([map { $_->{name} } @{$got->{spec}->{columns}}], ['id', 'n'],          "and runs the block, the keywords still bound");
    is($got->{spec}->{uniques},                         [{columns => ['n']}], "through the keywords");
    is($got->{spec}->{checks},                          [{sql => \'n > 0'}],  "table-level outside a column");
    is($DSLT::Schema::RAN,                              1,                    "The block ran once");
    $DSL->table_schema('DSLT::Schema');
    is($DSLT::Schema::RAN, 1, "and its spec is kept");

    load(<<'    EOT');
        package DSLT::SchemaSQL;
        use DBIx::QuickORM::DSL qw/:table/;
        table raw => sub {
            schema_sql postgresql => 'CREATE TABLE raw (a int)', any_mysql => \'CREATE TABLE raw (b int)', depends => ['things'];
            schema_sql sqlite => undef;
        };
    EOT
    is(
        $DSL->table_schema('DSLT::SchemaSQL'),
        {name => 'raw', raw => [{sql => {postgresql => 'CREATE TABLE raw (a int)', any_mysql => \'CREATE TABLE raw (b int)'}, depends => ['things']}, {sql => {sqlite => undef}, depends => []}]},
        "schema_sql gives dialect pairs, one entry per call with its own depends"
    );
    is($DSL->table_schema('DSLT::Schema::None'), undef, "A package with no schema gives undef");

    load(<<'    EOT');
        package DSLT::SchemaFill;
        use DBIx::QuickORM::DSL qw/:table/;
        table filled => schema { my $b = shift; column 'id' => sub { db_type 'integer' }; $b->fill(\['SELECT 1']) };

        package DSLT::SchemaRowClass;
        use DBIx::QuickORM::DSL qw/:table/;
        table classed => schema { my $b = shift; column 'id' => sub { db_type 'integer' }; $b->row_class(undef) };
    EOT
    like(dies { $DSL->table_schema('DSLT::SchemaFill') },     qr/calls fill\(\), which is for temporary tables only/,      "fill() in a schema block croaks");
    like(dies { $DSL->table_schema('DSLT::SchemaRowClass') }, qr/calls row_class\(\), which is for temporary tables only/, "row_class() in a schema block croaks");

    load(<<'    EOT');
        package DSLT::SchemaView;
        use DBIx::QuickORM::DSL qw/:view/;
        view active => schema {
            view_sql postgresql => \'SELECT 1', depends => ['things'];
            view_sql any => 'SELECT 2', columns => {n => 'integer'};
        };
    EOT
    is(
        $DSL->table_schema('DSLT::SchemaView'),
        {name => 'active', view => {entries => [{sql => {postgresql => \'SELECT 1'}, depends => ['things'], columns => {}}, {sql => {any => 'SELECT 2'}, depends => [], columns => {n => 'integer'}}]}},
        "view_sql makes the table a view, its calls adding up"
    );

    load('package DSLT::ViewInTable; use DBIx::QuickORM::DSL qw/:table/; table vt => schema { view_sql any => "SELECT 1" };');
    like(dies { $DSL->table_schema('DSLT::ViewInTable') }, qr/DSLT::ViewInTable has 'view_sql', so it is a view\. Declare it with 'view' in place of 'table'/, "view_sql needs a view");
    load('package DSLT::ViewNoSQL; use DBIx::QuickORM::DSL qw/:view/; view vn => schema { column "a" => {db_type => "int"} };');
    like(dies { $DSL->table_schema('DSLT::ViewNoSQL') },                                                                                                qr/DSLT::ViewNoSQL is a view, and its 'schema' block has no query\. Add it with 'view_sql'/,           "and a view's schema block gives view_sql");
    like(dies { load('package DSLT::ViewRaw; use DBIx::QuickORM::DSL qw/:view/; view vr => sub { schema_sql any => "CREATE VIEW vr AS SELECT 1" };') }, qr/^'schema_sql' is for tables\. For a view, write the query with 'view_sql' inside a 'schema' block/, "not schema_sql");
    is($DSL->table_spec('DSLT::SchemaView')->{kind}, 'view', "A view records its kind");

    load('package DSLT::ViewMix; use DBIx::QuickORM::DSL qw/:view/; view mix => schema { view_sql any => "SELECT 1"; column "a" => {db_type => "int"} };');
    like(dies { $DSL->table_schema('DSLT::ViewMix') }, qr/has 'view_sql' and also describes a table/, "A view describes no table");
    load('package DSLT::ViewTwice; use DBIx::QuickORM::DSL qw/:view/; view twice => schema { view_sql any => "SELECT 1"; view_sql any => "SELECT 2" };');
    like(dies { $DSL->table_schema('DSLT::ViewTwice') }, qr/has 'any' in two view_sql calls/, "and gives each dialect once");
    load('package DSLT::ViewOpt; use DBIx::QuickORM::DSL qw/:view/; view opt => schema { view_sql any => "SELECT 1", materialized => 1 };');
    like(dies { $DSL->table_schema('DSLT::ViewOpt') }, qr/got 'materialized', which is not a dialect .* or an option \(columns, depends\)/, "and takes only depends and columns");

    load(<<'    EOT');
        package DSLT::OrmSchema;
        use DBIx::QuickORM::DSL qw/:orm/;
        our $RAN = 0;
        orm {
            schema {
                my $b = shift;
                $RAN++;
                setting search_path => 'app';
                extension 'pgcrypto';
                schema_footer any => \'SELECT 1';
                $b->schema_header(postgresql => 'SELECT 2');
            };
        };
    EOT
    is($DSLT::OrmSchema::RAN, 0, "The orm block's schema block does not run when the class loads");
    ok(!has_sub('DSLT::OrmSchema', $_), "'$_' is removed with the orm block's keywords") for qw/schema setting extension schema_header schema_footer/;
    is(
        $DSL->orm_schema('DSLT::OrmSchema'),
        {settings => [['search_path', 'app']], extensions => ['pgcrypto'], header => [{postgresql => 'SELECT 2'}], footer => [{any => \'SELECT 1'}]},
        "orm_schema() runs it, the keywords still bound"
    );
    $DSL->orm_schema('DSLT::OrmSchema');
    is($DSLT::OrmSchema::RAN, 1, "once");
    ok(!$DSL->orm_spec('DSLT::OrmSchema')->{schema}, "It stays out of the orm spec");
    is($DSL->orm_schema('DSLT::Schema'), undef, "A package without one gives undef");
    like(dies { load('package DSLT::OrmTwice; use DBIx::QuickORM::DSL qw/:orm/; orm { schema { 1 }; schema { 2 } };') }, qr/has two 'schema' blocks/,                                                "One schema block per orm block");
    like(dies { load('package DSLT::OrmSet; use DBIx::QuickORM::DSL qw/:orm/; orm { setting a => 1 };') },               qr/'setting' can only be used inside the 'schema' block of an 'orm' block/, "Its keywords work only inside it");
    load('package DSLT::OrmSQL; use DBIx::QuickORM::DSL qw/:orm/; orm { schema { schema_sql any => "x" } };');
    like(dies { $DSL->orm_schema('DSLT::OrmSQL') }, qr/^'schema_sql' is for tables\. Inside an orm block's 'schema' block, use 'schema_header' or 'schema_footer'/, "schema_sql is not for the orm");

    my $t = sub { my ($pkg, $body) = @_; load("package $pkg; use DBIx::QuickORM::DSL qw/:table/; $body") };
    like(dies { $t->('DSLT::SQLTwice', 'table x => sub { schema_sql any => "x"; schema_sql any => "y" };') }, qr/^The table 'x' has 'any' in two 'schema_sql' calls/,                                                  "A dialect once across calls");
    like(dies { $t->('DSLT::Mixed',    'table x => sub { schema { 1 }; schema_sql any => "y" };') },          qr/^The table 'x' has a 'schema' block, so it takes no 'schema_sql'/,                                    "Not with a schema block");
    like(dies { $t->('DSLT::Mixed2',   'table x => sub { schema_sql any => "y"; schema { 1 } };') },          qr/^The table 'x' has 'schema_sql', so it takes no 'schema' block/,                                      "in either order");
    like(dies { $t->('DSLT::SchTwice', 'table x => sub { schema { 1 }; schema { 2 } };') },                   qr/^The table 'x' has two 'schema' blocks/,                                                              "One schema block per table");
    like(dies { $t->('DSLT::BadSQL',   'table x => sub { schema_sql no_such_db => "x" };') },                 qr/got 'no_such_db', which is not a dialect/,                                                            "schema_sql names known dialects");
    like(dies { $t->('DSLT::BadForm',  'table x => sub { schema_sql "x" };') },                               qr/'schema_sql' takes dialect => \$sql pairs/,                                                           "as pairs");
    like(dies { $t->('DSLT::BadDep',   'table x => sub { schema_sql any => "x", depends => "a" };') },        qr/'depends' as an arrayref/,                                                                            "and depends is a list");
    like(dies { $t->('DSLT::BadOpt',   'table x => sub { schema_sql any => "x", after => 1 };') },            qr/got 'after', which is not a dialect .* or an option \(depends\)/,                                     "and takes only depends");
    like(dies { $t->('DSLT::TopSQL',   'schema_sql any => "x";') },                                           qr/^'schema_sql' can only be used inside a 'table' sub/,                                                 "schema_sql goes inside a table");
    like(dies { $t->('DSLT::TopSch',   'schema { 1 };') },                                                    qr/^A 'schema' block goes in an orm block, in a 'table' or 'view' sub, or after a table or view's name/, "and so does a schema block in void context");

    load('package DSLT::Early; use DBIx::QuickORM::DSL qw/:table/; our $code = \&column; our $nn = \&not_null;');
    no warnings 'once';
    like(dies { $DSLT::Early::code->('a', {db_type => 'int'}) }, qr/^'column' can only be used inside a 'schema' block, or a temp_table\(\) callback with :temp/, "Keywords croak outside a running schema block");
    like(dies { $DSLT::Early::nn->() },                          qr/^'not_null' can only be used inside a column: column 'name' => sub \{ not_null \.\.\. \}/,    "and column keywords outside a column");
};

subtest context => sub {
    load(<<'    EOT');
        package DSLT::Ctx;
        use DBIx::QuickORM::DSL qw/:table/;
        our $block = schema { column 'a' => {db_type => 'int'} };
        table ctx => $block;
    EOT
    no warnings 'once';
    isa_ok($DSLT::Ctx::block, ['DBIx::QuickORM::DSL::Schema'], "A schema block used as a value gives the block");
    is([map { $_->{name} } @{$DSL->table_schema('DSLT::Ctx')->{spec}->{columns}}], ['a'], "which table takes");

    load('package DSLT::CtxLast; use DBIx::QuickORM::DSL qw/:table/; table last => sub { omit "a"; schema { column "a" => {db_type => "int"} } };');
    is($DSL->table_schema('DSLT::CtxLast')->{name}, 'last', "A schema block last in a table sub attaches to it");

    load('package DSLT::CtxOrm; use DBIx::QuickORM::DSL qw/:orm/; orm { tables []; schema { extension "x" } };');
    is($DSL->orm_schema('DSLT::CtxOrm')->{extensions}, ['x'], "and last in an orm block to the orm");
};

subtest inline => sub {
    load(<<'    EOT');
        package DSLT::Inline;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm {
            row_class undef;
            table 'plain';
            table users => sub {
                omit 'bio';
                row_class 'My::User';
                schema { column 'id' => {db_type => 'int'} };
            };
            table tags => schema { column 'name' => {db_type => 'text'} };
            view active => sub { pk 'id' };
        };
    EOT
    is([$DSL->orm_tables('DSLT::Inline')],                                       [map { "DSLT::Inline/$_" } qw/plain users tags active/],                      "orm_tables() lists the orm block's tables and views, in order");
    is($DSL->orm_spec('DSLT::Inline'),                                           {row_class => undef},                                                         "They stay out of the orm spec, where row_class is the ORM-wide default");
    is($DSL->table_spec('DSLT::Inline/plain'),                                   {kind => 'table', name => 'plain'},                                           "A name alone");
    is($DSL->table_spec('DSLT::Inline/users'),                                   {kind => 'table', name => 'users', omit => ['bio'], row_class => 'My::User'}, "A sub gives its settings, row_class the table's own");
    is($DSL->table_spec('DSLT::Inline/active'),                                  {kind => 'view', name => 'active', pks => ['id']},                            "Views too");
    is($DSL->table_schema('DSLT::Inline/users')->{spec}->{columns}->[0]->{name}, 'id',                                                                         "A schema block inside the sub");
    is($DSL->table_schema('DSLT::Inline/tags')->{spec}->{columns}->[0]->{name},  'name',                                                                       "or after the name");
    is($DSL->table_schema('DSLT::Inline/plain'),                                 undef,                                                                        "and none without");

    like(dies { load('package DSLT::InTbl; use DBIx::QuickORM::DSL qw/:orm/; orm { table t => sub { table "u" } };') }, qr/^A 'table' cannot be given inside another block/,                           "A table inside a table croaks");
    like(dies { load('package DSLT::OrmTop; use DBIx::QuickORM::DSL qw/:orm/; table "t";') },                           qr/^DSLT::OrmTop is an ORM class, so 'table' belongs inside its orm block at/, "An ORM class gives its tables inside its orm block");

    load(<<'    EOT');
        package DSLT::Helper;
        sub add { DSLT::Inline2::table('helped') }
        package DSLT::Inline2;
        use DBIx::QuickORM::DSL qw/:orm/;
        orm { DSLT::Helper::add(); table 'own' };
    EOT
    is([$DSL->orm_tables('DSLT::Inline2')], ['DSLT::Inline2/helped', 'DSLT::Inline2/own'], "A table a helper in another package gives during the orm block is the ORM's");

    load('package DSLT::ByName; use DBIx::QuickORM::DSL qw/orm tables table/; orm { table "named" };');
    is([$DSL->orm_tables('DSLT::ByName')], ['DSLT::ByName/named'], "The orm block's keywords may be imported by name, table among them");

    load('package DSLT::ByName2; use DBIx::QuickORM::DSL qw/:orm/; use DBIx::QuickORM::DSL qw/table/; orm { table "again" };');
    is([$DSL->orm_tables('DSLT::ByName2')], ['DSLT::ByName2/again'], "even in a later use");
};

# Builds a table class from a schema block, giving its table_schema() spec, or the error.
my $SCHEMA_N = 0;

sub schema_spec {
    my ($body) = @_;
    my $package = 'DSLT::Cols' . ++$SCHEMA_N;
    load("package $package; use DBIx::QuickORM::DSL qw/:table/; table t$SCHEMA_N => schema { $body };");
    return $DSL->table_schema($package)->{spec};
}

subtest columns => sub {
    my $spec = schema_spec(<<'    EOT');
        column 'id'    => sub { db_type 'integer'; primary_key; identity };
        column 'email' => {db_type => 'citext', not_null => 1, unique => 1};
        column 'org'   => sub { db_type 'integer'; references 'orgs', 'id', {on_delete => 'cascade'}; indexed };
        column 'note'  => \'text NOT NULL';
        column 'bare';
    EOT
    is(
        $spec->{columns},
        [
            {name => 'id',    db_type => 'integer', primary_key => 1,                                                         identity => 1},
            {name => 'email', db_type => 'citext',  not_null    => 1,                                                         unique   => 1},
            {name => 'org',   db_type => 'integer', references  => {table => 'orgs', column => 'id', on_delete => 'cascade'}, indexed  => 1},
            {name => 'note',  sql     => \'text NOT NULL'},
            {name => 'bare'},
        ],
        "A column takes a block, a hashref, or SQL, or nothing"
    );
    is($spec->{pk}, ['id'], "primary_key in a column marks it");

    $spec = schema_spec(<<'    EOT');
        column 'a' => sub {
            db_type {postgresql => 'text', any => 'varchar(10)'};
            type 'JSON';
            not_null;
            default 'x';
            check \'length(a) > 0';
            collate {postgresql => 'C', any => 'BINARY'};
        };
        column 'b' => sub { db_type 'integer'; generated \'1 + 1'; indexed {postgresql => {using => 'hash'}, sqlite => undef} };
        column 'c' => sub { db_type 'integer'; references 'others' };
        column 'd' => sub { db_type 'integer'; references 'others', {on_update => 'cascade'} };
        column 'e' => sub { enum 'mood'; default \"'happy'" };
        column 'f' => sub { enum 'DSLT::NS', 'mood' };
        column 'g' => sub { enum [qw/x y/] };
        column 'h' => {references => ['others', 'id'], db_type => 'integer'};
        column 'i' => {references => 'others', db_type => 'integer'};
        column 'j' => sub { db_type 'bigint'; unique; identity {sqlite => 0, any => 1} };
    EOT
    is(
        $spec->{columns},
        [
            {name => 'a', db_type => {postgresql => 'text', any => 'varchar(10)'}, type => 'JSON', not_null => 1, default => 'x', check => \'length(a) > 0', collate => {postgresql => 'C', any => 'BINARY'}},
            {name => 'b', db_type => 'integer', generated  => \'1 + 1', indexed => {postgresql => {using => 'hash'}, sqlite => undef}},
            {name => 'c', db_type => 'integer', references => {table => 'others', column => 'c'}},
            {name => 'd', db_type => 'integer', references => {table => 'others', column => 'd', on_update => 'cascade'}},
            {name => 'e', enum    => 'mood',    default    => \"'happy'"},
            {name => 'f', enum    => {namespace => 'DSLT::NS', name => 'mood'}},
            {name => 'g', enum    => [qw/x y/]},
            {name => 'h', db_type => 'integer', references => {table => 'others', column => 'id'}},
            {name => 'i', db_type => 'integer', references => {table => 'others', column => 'i'}},
            {name => 'j', db_type => 'bigint',  unique     => 1, identity => {sqlite => 0, any => 1}},
        ],
        "Every column keyword gives its option, references defaulting to the column's own name"
    );

    like(dies { schema_spec(q{not_null}) },                                                               qr/^'not_null' can only be used inside a column: column 'name' => sub \{ not_null \.\.\. \}/,                  "A column keyword directly in a schema block croaks");
    like(dies { schema_spec(q{db_type 'integer'}) },                                                      qr/^'db_type' can only be used inside a column/,                                                               "every one ('db_type')");
    like(dies { schema_spec(q{identity}) },                                                               qr/^'identity' can only be used inside a column/,                                                              "every one ('identity')");
    like(dies { schema_spec(q{default 1}) },                                                              qr/^'default' can only be used inside a column/,                                                               "every one ('default')");
    like(dies { schema_spec(q{generated \'1'}) },                                                         qr/^'generated' can only be used inside a column/,                                                             "every one ('generated')");
    like(dies { schema_spec(q{collate 'C'}) },                                                            qr/^'collate' can only be used inside a column/,                                                               "every one ('collate')");
    like(dies { schema_spec(q{indexed}) },                                                                qr/^'indexed' can only be used inside a column/,                                                               "every one ('indexed')");
    like(dies { schema_spec(q{references 'orgs'}) },                                                      qr/^'references' can only be used inside a column/,                                                            "every one ('references')");
    like(dies { schema_spec(q{type 'JSON'}) },                                                            qr/^'type' can only be used inside a 'table' or 'view' sub, or a column/,                                      "'type' in a schema block but not a column croaks");
    like(dies { schema_spec(q{enum 'mood'}) },                                                            qr/^'enum' can only be used inside a column, in an orm block, or outside any block to define an enum/,         "and so does 'enum'");
    like(dies { schema_spec(q{column 'a' => sub { db_type 'int'; foreign_key 'a' => {table => 'o'} }}) }, qr/^Inside a column, write 'references' instead of 'foreign_key'/,                                             "foreign_key croaks inside a column");
    like(dies { schema_spec(q{column 'a' => sub { db_type 'int'; add_index 'a' }}) },                     qr/^Inside a column, index it with 'indexed'/,                                                                 "and add_index");
    like(dies { schema_spec(q{column 'a' => sub { column 'b' }}) },                                       qr/^'column' cannot be used inside another column/,                                                            "and column");
    like(dies { schema_spec(q{column 'a' => sub { not_null; not_null }}) },                               qr/^column 'a' has 'not_null' twice/,                                                                          "A keyword given twice in one column croaks");
    like(dies { schema_spec(q{column 'a' => sub { db_type 'int'; db_type 'text' }}) },                    qr/^column 'a' has 'db_type' twice/,                                                                           "for every keyword");
    like(dies { schema_spec(q{column 'a' => sub { not_null 1 }}) },                                       qr/^'not_null' takes no arguments inside a column/,                                                            "A flag takes no arguments");
    like(dies { schema_spec(q{column 'a' => sub { db_type 'a', 'b' }}) },                                 qr/^'db_type' takes one argument/,                                                                             "and the others one");
    like(dies { schema_spec(q{column 'a' => sub { indexed 1, 2 }}) },                                     qr/^'indexed' takes nothing, or a hashref of dialect => index options/,                                        "indexed nothing or a hash");
    like(dies { schema_spec(q{column 'a' => sub { identity 1, 2 }}) },                                    qr/^'identity' takes nothing, or a hashref of dialect => true or false/,                                       "and identity");
    like(dies { schema_spec(q{column 'a' => sub { references }}) },                                       qr/^'references' takes a table, then optionally its column/,                                                   "references a table first");
    like(dies { schema_spec(q{column 'a' => sub { enum 'x', 'y', 'z' }}) },                               qr/^'enum' in a column takes an enum's name, a namespace and a name, or an arrayref of values/,                "enum one of its forms");
    like(dies { schema_spec(q{column 'a' => sub { enum mood => [qw/a b/] }}) },                           qr/^Define enums in the orm block or outside any block: enum NAME => \\\@values, then use one with enum NAME/, "Defining an enum inside a column croaks");
    like(dies { schema_spec(q{column 'a' => sub { enum 'mood'; db_type 'text' }}) },                      qr/^column 'a': 'enum' sets the column's type, so it takes no 'db_type' or 'type'/,                            "An enum column takes no db_type");
    like(dies { schema_spec(q{column 'a', 'b', 'c'}) },                                                   qr/^'column' takes a name, then a block, a hashref of options, or SQL/,                                        "column takes a name and one more");
    like(dies { schema_spec(q{column 'a' => {nullable => 1}}) },                                          qr/^column 'a' got unknown option\(s\): nullable/,                                                             "A hash's keys are the keywords");
};

subtest table_constraints => sub {
    my $spec = schema_spec(<<'    EOT');
        column 'a'     => {db_type => 'integer'};
        column 'b'     => {db_type => 'integer'};
        column 'email' => {db_type => 'text'};
        column 'org'   => {db_type => 'integer'};
        primary_key ['a', 'b'];
        unique ['email', 'org'] => {name => 'one_email'};
        unique 'b';
        check \'a > 0' => {name => 'positive'};
        foreign_key 'org' => {table => 'orgs', columns => 'id', on_delete => 'cascade'};
        foreign_key ['a', 'b'] => {table => 'pairs', name => 'pairs_fk'};
        add_index 'email' => {name => 'email_idx'};
        add_index ['a', 'org'];
    EOT
    is($spec->{pk},      ['a', 'b'],                                                               "primary_key outside a column sets the table's key");
    is($spec->{uniques}, [{columns => ['email', 'org'], name => 'one_email'}, {columns => ['b']}], "unique outside a column is a constraint");
    is($spec->{checks},  [{sql => \'a > 0', name => 'positive'}],                                  "and check");
    is($spec->{indexes}, [{columns => ['email'], name => 'email_idx'}, {columns => ['a', 'org']}], "add_index");
    is(
        $spec->{foreign_keys},
        [
            {columns => ['org'],    table => 'orgs',  their_columns => ['id'],     on_delete => 'cascade'},
            {columns => ['a', 'b'], table => 'pairs', their_columns => ['a', 'b'], name      => 'pairs_fk'},
        ],
        "foreign_key, the other table's columns named the same without 'columns'"
    );

    $spec = schema_spec(q{column 'a' => {db_type => 'integer'}; primary_key 'a'});
    is($spec->{pk}, ['a'], "primary_key takes one column too");

    like(dies { schema_spec(q{column 'a' => {db_type => 'int'}; primary_key 'a', 'b'}) },         qr/^primary_key\(\) takes one column name or an arrayref of them/,                                 "primary_key takes one argument");
    like(dies { schema_spec(q{column 'a' => {db_type => 'int'}; unique 'a', {name => 'x'}, 1}) }, qr/^add_unique\(\) takes one column or an arrayref of columns/,                                    "unique takes a target and options");
    like(dies { schema_spec(q{column 'a' => {db_type => 'int'}; foreign_key 'a' => {}}) },        qr/^add_foreign_key\(\) needs the other table/,                                                    "foreign_key needs its table");
    like(dies { schema_spec(q{column 'a' => {db_type => 'int'}; add_index 'zz'}) },               qr/^The table '\w+' uses the column 'zz' in a key or an index, but has no column of that name at/, "A constraint on a missing column croaks");
};

subtest table_options => sub {
    my $spec = schema_spec(<<'    EOT');
        column 'a' => {db_type => 'integer'};
        table_options any_mysql => 'ROW_FORMAT=COMPRESSED', postgresql => undef;
        table_options mysql => \'ENGINE=InnoDB';
    EOT
    is($spec->{table_options}, [{any_mysql => 'ROW_FORMAT=COMPRESSED', postgresql => undef}, {mysql => \'ENGINE=InnoDB'}], "table_options adds an entry per call");

    like(dies { schema_spec(q{column 'a' => sub { db_type 'int'; table_options any => 'x' }}) },     qr/^'table_options' is for the table\. Call it outside the column/, "table_options croaks inside a column");
    like(dies { schema_spec(q{column 'a' => {db_type => 'int'}; table_options no_such_db => 'x'}) }, qr/^table_options\(\) got 'no_such_db', which is not a dialect/,    "table_options croaks on a key that is not a dialect");
    like(
        dies { load(q{package DSLT::OptsRaw; use DBIx::QuickORM::DSL qw/:table/; table opts_raw => sub { schema_sql any => 'CREATE TABLE opts_raw (a int)'; table_options any_mysql => 'ROW_FORMAT=COMPRESSED' };}) },
        qr/^Call 'table_options' in the table's 'schema' block\. For a table given by 'schema_sql', put the options in that SQL/,
        "table_options croaks in a table given by schema_sql",
    );
    load(q{package DSLT::OptsView; use DBIx::QuickORM::DSL qw/:view/; view opts_view => schema { view_sql any => 'SELECT 1 AS a'; table_options any => 'x' };});
    like(dies { $DSL->table_schema('DSLT::OptsView') }, qr/has 'view_sql' and also describes a table/, "nor does a view");
};

subtest type => sub {
    load('package DSLT::TypeTable; use DBIx::QuickORM::DSL qw/:table/; table typed => sub { type tok => "UUID"; schema { column "tok" => sub { type "UUID"; db_type "text" } } };');
    is($DSL->table_spec('DSLT::TypeTable')->{types},             {tok => 'UUID'},                                      "'type' in a table sub is the field-type override");
    is($DSL->table_schema('DSLT::TypeTable')->{spec}->{columns}, [{name => 'tok', type => 'UUID', db_type => 'text'}], "and in a column the ORM type of the column");
    like(dies { DBIx::QuickORM::DSL::type(a => 'JSON') }, qr/^'type' can only be used inside a 'table' or 'view' sub, or a column/, "Outside both it croaks");
};

subtest temp => sub {
    require DBIx::QuickORM::SchemaBuilder::Table;

    like(dies { load('package DSLT::TempMix; use DBIx::QuickORM::DSL qw/:temp :table/;') }, qr/^Import :temp in a 'use' of its own, after this package's blocks/, ":temp with anything else in one use croaks");
    like(dies { load('package DSLT::TempKw; use DBIx::QuickORM::DSL qw/enum :temp/;') },    qr/^Import :temp in a 'use' of its own/,                              "even a keyword");

    load(<<'    EOT');
        package DSLT::Temp;
        use DBIx::QuickORM::DSL qw/:table/;
        table reports => schema { column 'id' => sub { db_type 'integer'; primary_key } };

        BEGIN { main::ok(main::has_sub('DSLT::Temp', $_), "'$_' is imported before :temp") for qw/table omit schema enum/ }
        use DBIx::QuickORM::DSL ':temp';
        BEGIN { main::ok(!main::has_sub('DSLT::Temp', $_), ":temp removes '$_'") for qw/table omit schema schema_sql view_sql/ }
        BEGIN { main::ok(main::has_sub('DSLT::Temp', $_), ":temp imports '$_'") for qw/column db_type type not_null primary_key identity unique default check collate generated references indexed enum foreign_key add_index table_options fill row_class/ }
        our $CB = sub {
            column 'score' => sub { db_type 'integer'; not_null };
            column 'rank'  => {db_type => 'integer'};
            add_index 'score';
            row_class undef;
            fill \['SELECT 1, 2'];
            return 'returned';
        };
        no DBIx::QuickORM::DSL;
    EOT
    is($DSL->table_spec('DSLT::Temp')->{name},                           'reports', "A block compiled before :temp still runs");
    is($DSL->table_schema('DSLT::Temp')->{spec}->{columns}->[0]->{name}, 'id',      "and so does a schema block");
    ok(!has_sub('DSLT::Temp', $_), "'$_' is gone after the trailing 'no'") for qw/column fill row_class enum/;

    my $builder = DBIx::QuickORM::SchemaBuilder::Table->new(name => 'tmp');
    no warnings 'once';
    is($DSL->_temp_building($builder, $DSLT::Temp::CB), 'returned', "A callback compiled under :temp runs, giving what it returns");
    my $spec = $builder->spec;
    is($spec->{columns},   [{name => 'score', db_type => 'integer', not_null => 1}, {name => 'rank', db_type => 'integer'}], "its keywords act on the builder");
    is($spec->{indexes},   [{columns => ['score']}],                                                                         "table keywords too");
    is($spec->{row_class}, undef,                                                                                            "row_class sets the builder's");
    is($builder->_fill,    \['SELECT 1, 2'],                                                                                 "and fill fills it");

    like(dies { DBIx::QuickORM::DSL::fill(\['SELECT 1']) }, qr/^'fill' can only be used inside a 'schema' block, or a temp_table\(\) callback with :temp/, "fill croaks outside a callback");
    load('package DSLT::FillSchema; use DBIx::QuickORM::DSL qw/:table/; use DBIx::QuickORM::DSL qw/fill/; table fs => schema { fill \["SELECT 1"] };');
    like(dies { $DSL->table_schema('DSLT::FillSchema') }, qr/^'fill' can only be used in a temp_table\(\) callback/, "and in a schema block");
};

subtest enums => sub {
    my $at = qr/at \(eval \d+\)\S* line \d+/;    # \S*: under a debugger or Devel::Cover, Perl adds [FILE:LINE] to the name of an eval

    load(<<'    EOT');
        package DSLE::ORM;
        use DBIx::QuickORM::DSL qw/:orm enum/;
        enum mood => [qw/happy sad/];
        orm { };
        enum mood => [qw/happy sad/];
    EOT
    is([$DSL->enum_values('DSLE::ORM', 'mood', 'x')], ['mood', [qw/happy sad/]], "An ORM class defines an enum for itself at its top level, again with the same values");

    load('package DSLE::ORM::Enums; use DBIx::QuickORM::DSL "enum"; enum status => [qw/open closed/];');
    is([$DSL->enum_values('DSLE::ORM', 'status', 'x')], ['status', [qw/open closed/]], "A module under an ORM class defines one for the nearest ORM class in its name");

    load('package DSLE::ORM::Deep::Er; use DBIx::QuickORM::DSL "enum"; enum size => [qw/s m l/];');
    is([$DSL->enum_values('DSLE::ORM', 'size', 'x')], ['size', [qw/s m l/]], "however deep");

    load('package DSLE::Plain; use DBIx::QuickORM::DSL qw/enum/; enum "DSLE::Other", color => [qw/red blue/];');
    is([$DSL->enum_values('DSLE::Other', 'color',                                       'x')], ['color', [qw/red blue/]], "An explicit namespace defines it there");
    is([$DSL->enum_values('DSLE::ORM',   {namespace => 'DSLE::Other', name => 'color'}, 'x')], ['color', [qw/red blue/]], "and a column may name that namespace");
    is([$DSL->enum_values('DSLE::ORM',   [qw/a b/],                                     'x')], [undef,   [qw/a b/]],      "A one-off enum has no name");

    load('package DSLE::ISA; our @ISA = ("DBIx::QuickORM::ORM"); package DSLE::ISA::T; use DBIx::QuickORM::DSL "enum"; enum kind => ["k"];');
    is([$DSL->enum_values('DSLE::ISA', 'kind', 'x')], ['kind', ['k']], "A package that isa DBIx::QuickORM::ORM is an ORM class");

    like(
        dies { load('package DSLE::ORM::Again; use DBIx::QuickORM::DSL "enum"; enum mood => [qw/happy angry/];') },
        qr/^The enum 'mood' of DSLE::ORM, $at, is already defined with other values \(happy, sad\) $at/,
        "Defining it again with other values croaks"
    );
    like(dies { load('package DSLE::ORM::Order; use DBIx::QuickORM::DSL "enum"; enum mood => [qw/sad happy/];') }, qr/is already defined with other values/, "in another order too");

    like(dies { $DSL->enum_values('DSLE::ORM', 'nope',                                      "The column 'c' of the table 't'") }, qr/^The column 'c' of the table 't' uses the enum 'nope', but DSLE::ORM has no enum of that name\. Define it in the orm block of DSLE::ORM with enum nope => \[\.\.\.\] at/, "An unknown enum croaks");
    like(dies { $DSL->enum_values(undef,       'mood',                                      "The column 'c' of the table 't'") }, qr/uses the enum 'mood', but only an ORM class has named enums, and this ORM has no class of its own\. List the values instead, such as enum => \[\.\.\.\] at/,              "and so does a name without an ORM class");
    like(dies { $DSL->enum_values('DSLE::ORM', {namespace => 'DSLE::Nope', name => 'mood'}, 'x') },                               qr/^x uses the enum 'mood', but DSLE::Nope has no enum of that name\. /,                                                                                                     "or a namespace without it");

    like(dies { load('package DSLE::Bad1; use DBIx::QuickORM::DSL "enum"; enum "mood";') },                         qr/^'enum' takes a name and an arrayref of values, such as enum mood => \[\.\.\.\] or enum 'My::ORM', mood => \[\.\.\.\]/, "A definition needs values");
    like(dies { load('package DSLE::Bad2; use DBIx::QuickORM::DSL "enum"; enum mood => "a";') },                    qr/^'enum' takes a name and an arrayref of values/,                                                                        "as an arrayref");
    like(dies { load('package DSLE::Bad3; use DBIx::QuickORM::DSL "enum"; enum "not a ns", mood => ["a"];') },      qr/^'enum' takes a package name as its namespace, such as 'My::ORM'/,                                                      "A namespace is a package name");
    like(dies { load('package DSLE::Bad4; use DBIx::QuickORM::DSL "enum"; enum "DSLE::ORM", mood => [qw/a a/];') }, qr/^The enum 'mood' needs distinct plain strings as values/,                                                               "Values are distinct");
    like(dies { load('package DSLE::Bad5; use DBIx::QuickORM::DSL "enum"; enum "DSLE::ORM", mood => [];') },        qr/^The enum 'mood' needs distinct plain strings as values/,                                                               "and there are some");

    load('package DSLE::InOrm; use DBIx::QuickORM::DSL qw/:orm/; orm { enum mood => ["a", "b"] };');
    is([$DSL->enum_values('DSLE::InOrm', 'mood', 'x')], ['mood', [qw/a b/]], "The orm block defines an enum for its own class");
    like(dies { load('package DSLE::InOrmNS; use DBIx::QuickORM::DSL qw/:orm/; orm { enum "DSLE::ORM", mood => ["a"] };') }, qr/^Inside an orm block, 'enum' takes a name and an arrayref of values, such as enum mood => \[\.\.\.\] at/, "taking no namespace there");
    like(dies { load('package DSLE::InOrmStr; use DBIx::QuickORM::DSL qw/:orm/; orm { enum mood => "a" };') },               qr/^Inside an orm block, 'enum' takes a name and an arrayref of values/,                                     "and only an arrayref of values");
    load('package DSLE::InOrmSchema; use DBIx::QuickORM::DSL qw/:orm enum/; orm { schema { enum mood => ["a"] } };');
    like(dies { $DSL->orm_schema('DSLE::InOrmSchema') },                                                                          qr/^'enum' can only be used inside a column, in an orm block, or outside any block to define an enum/, "and in its schema block");
    like(dies { load('package DSLE::InTable; use DBIx::QuickORM::DSL qw/:table enum/; table t => sub { enum mood => ["a"] };') }, qr/^'enum' can only be used inside a column, in an orm block, or outside any block/,                   "and in a table block");

    # Defined before any ORM class in its name exists: it waits.
    load('package DSLE::Later::Enums; use DBIx::QuickORM::DSL "enum"; enum phase => [qw/new old/];');
    like(dies { $DSL->enum_values('DSLE::ORM', 'mood', 'x') }, qr/^The enum 'phase' at \(eval \d+\)\S* line \d+ belongs to no ORM class, because neither DSLE::Later::Enums nor a package above it in its name is an ORM class\. Put the ORM class first, as in enum 'My::ORM', phase => \[\.\.\.\]/, "A waiting definition with no ORM class croaks when an enum is looked up");
    is([$DSL->enum_values('DSLE::ORM', [qw/a/], 'x')], [undef, ['a']], "but not for a one-off");
    load('package DSLE::Later; use DBIx::QuickORM::DSL qw/:orm/; orm { };');
    is([$DSL->enum_values('DSLE::Later', 'phase', 'x')], ['phase', [qw/new old/]],   "Once its ORM class exists, it is placed there");
    is([$DSL->enum_values('DSLE::ORM',   'mood',  'x')], ['mood',  [qw/happy sad/]], "and lookups work again");

    # A parent module that exists but fails to load reports its own error.
    {
        require File::Temp;
        my $dir = File::Temp::tempdir(CLEANUP => 1);
        mkdir "$dir/DSLE";
        open(my $fh, '>', "$dir/DSLE/Broken.pm") or die $!;
        print $fh "package DSLE::Broken;\nthis is not perl(\n1;\n";
        close($fh);
        local @INC = ($dir, @INC);
        like(dies { load(q{package DSLE::Broken::Enums; use DBIx::QuickORM::DSL 'enum'; enum mood => ['a']}) }, qr/syntax error/, "A parent module's compile error is not swallowed");
    }
};

subtest accessors => sub {
    load('package DSLT::AccOn; use DBIx::QuickORM::DSL ":row"; row { parent; accessors };');
    is(DSLT::AccOn->qorm_accessors, 1, "accessors with no argument defines qorm_accessors() returning 1");

    load('package DSLT::AccOff; use DBIx::QuickORM::DSL ":row"; row { parent "DSLT::AccOn"; accessors 0 };');
    is(DSLT::AccOff->qorm_accessors, 0, "accessors 0 opts a subclass out");

    load('package DSLT::AccTrue; use DBIx::QuickORM::DSL ":row"; row { parent; accessors "yes" };');
    is(DSLT::AccTrue->qorm_accessors, 1, "a true argument gives 1");

    ok(!has_sub('DSLT::AccOn', 'accessors'), "The keyword is removed after the block");
    like(dies { load('package DSLT::AccTwo; use DBIx::QuickORM::DSL ":row"; row { accessors 1, 2 };') }, qr/'accessors' takes no argument or one boolean/, "Two arguments croak");
    like(dies { DBIx::QuickORM::DSL::accessors() },                                                      qr/'accessors' can only be used inside 'row'/,    "Outside a row block it croaks");
};

subtest outside => sub {
    like(dies { DBIx::QuickORM::DSL::omit('x') },      qr/^'omit' can only be used inside 'table' or 'view' at /,               "A keyword outside its block croaks");
    like(dies { DBIx::QuickORM::DSL::row_class('x') }, qr/^'row_class' can only be used inside 'orm' or 'table' or 'view' at /, "naming every block that takes it");
};

subtest error_context => sub {
    # Each block runs from a string named "dsl" so the lines are known.
    my $one = <<'EOT';
package My::DSLErr::One;
use DBIx::QuickORM::DSL ':orm';
orm {
    table users => sub {
        schema_sql 'x';
    };
};
1;
EOT
    ok(!eval "#line 1 dsl\n$one", "A bad keyword dies");
    like($@, qr/^'schema_sql' takes dialect => \$sql pairs at .*\n    \(from table\(\) at dsl line \d+\)\n    \(from orm\(\) at dsl line \d+\)\n\z/, "Its error keeps its line and gains each enclosing call");

    my $two = <<'EOT';
package My::DSLErr::Two;
use DBIx::QuickORM::DSL ':orm';
orm {
    table things => schema {
        column id => {db_type => 'integer', bogus => 1};
    };
};
1;
EOT
    eval "#line 1 dsl\n$two" or die $@;
    like(
        dies { My::DSLErr::Two->build_sql(dialect => 'sqlite') },
        qr/^column 'id' got unknown option\(s\): bogus\. It takes: [\w, ]+ at .*\n    \(from column\(\) at dsl line 5\)\n    \(from schema\(\) at dsl line \d+\)\n/,
        "A schema block's error names the column and schema calls when it runs"
    );

    require DBI;
    require DBIx::QuickORM;
    my $orm   = DBIx::QuickORM->new(dbh => DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1}));
    my $three = <<'EOT';
package My::DSLErr::Three;
use DBIx::QuickORM::DSL ':temp';
$orm->temp_table(sub {
    column x => {db_type => 'integer', bogus => 1};
});
1;
EOT
    ok(!eval "#line 1 dsl\n$three", "A bad temp_table block dies");

    # Perl 5.45 reports a call whose block spans lines at its first line, older perls at its last.
    my $probe   = sub { (caller)[2] };
    my $first   = __LINE__ + 1;
    my $reports = $probe->(sub {
        1;
    });
    my $tt_line = $reports == $first ? 3 : 5;
    like($@, qr/\n    \(from column\(\) at dsl line 4\)\n    \(from temp_table\(\) at dsl line $tt_line\)\n\z/, "and its error names the column and temp_table calls");
};

done_testing;
