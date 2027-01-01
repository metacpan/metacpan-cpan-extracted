# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use File::Temp;
use DBIx::QuickORM;

{

    package GenT::Shared;
    use parent 'DBIx::QuickORM::Row';
}
{

    package GenT::Own;
    use parent 'DBIx::QuickORM::Row';
}
{

    package GenT::Base;
    use parent 'DBIx::QuickORM::Row';
}
{

    package GenT::OptIn;
    use parent 'DBIx::QuickORM::Row';
    sub qorm_accessors { 1 }
}

sub dbh {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do($_)
        for (
        "CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)",
        "CREATE TABLE user_posts (id INTEGER PRIMARY KEY, user_id INTEGER REFERENCES users (id))",
        "CREATE TABLE orgs (id INTEGER PRIMARY KEY, name TEXT)",
        "CREATE TABLE tags (id INTEGER PRIMARY KEY, name TEXT)",
        "CREATE TABLE logs (msg TEXT)",
        );
    return $dbh;
}

sub orm { DBIx::QuickORM->new(dbh => dbh(), @_) }

sub classes_of {
    my ($orm) = @_;
    my $tables = $orm->db_map->dump;
    return {map { ($_ => $tables->{$_}->{row_class}) } keys %$tables};
}

subtest generate => sub {
    my $orm = orm(
        generate_row_classes => 'GenT::A',
        row_classes          => {orgs => 'GenT::Own', tags => 'GenT::Shared', logs => 'GenT::Shared'},
    );

    is($orm->generate_row_classes, {namespace => 'GenT::A', accessors => 0}, "generate_row_classes() returns the argument as a hashref");
    is(
        classes_of($orm),
        {
            users      => 'GenT::A::Users',
            user_posts => 'GenT::A::UserPosts',
            orgs       => 'GenT::Own',
            tags       => 'GenT::A::Tags',
            logs       => 'GenT::A::Logs',
        },
        "A class only one table uses is kept, and the others get a class named after the table"
    );

    is(\@GenT::A::Users::ISA, ['DBIx::QuickORM::Row'], "A table on the default row class gets a subclass of it");
    is(\@GenT::A::Tags::ISA,  ['GenT::Shared'],        "A table on a shared class gets a subclass of that class");
    is(\@GenT::A::Logs::ISA,  ['GenT::Shared'],        "for each table that shares it");

    is(GenT::A::Users->qorm_single_table, 'users', "A generated class names its table");
    ok(!defined(&GenT::A::Users::qorm_accessors), "and with accessors off, does not define qorm_accessors()");

    my $user = $orm->insert(users => {name => 'Ann'});
    is(ref($user), 'GenT::A::Users', "Rows are built with the generated class");
    isa_ok($user,                               ['DBIx::QuickORM::Row'], "and pass isa checks against the parent");
    isa_ok($orm->insert(tags => {name => 'x'}), ['GenT::Shared'],        "including a shared parent");
    is(ref($orm->insert(orgs => {name => 'o'})), 'GenT::Own', "An exclusive class is used as it is");
};

subtest hashref => sub {
    my $orm = orm(generate_row_classes => {namespace => 'GenT::H', accessors => 1});
    is($orm->generate_row_classes, {namespace => 'GenT::H', accessors => 1}, "The hashref form takes the namespace and accessors");
    ok(GenT::H::Users->can('name'), "and accessors gives the generated classes accessors");

    like(dies { orm(generate_row_classes => $_) },                                   qr/^'generate_row_classes' needs a 'namespace' to name the classes under/, "A hashref without a namespace croaks") for ({}, {accessors => 1});
    like(dies { orm(generate_row_classes => {namespace => 'GenT::H', fresh => 1}) }, qr/^'generate_row_classes' has the unknown key\(s\) fresh/,                "and so does 'fresh'");

    like(dies { orm(generate_row_classes => {namespace => 'GenT::H', base => 'X'}) },     qr/^'generate_row_classes' has the unknown key\(s\) base\. Only 'namespace' and 'accessors' are supported/, "An unknown key croaks");
    like(dies { orm(generate_row_classes => {namespace => 'Bad::'}) },                    qr/^'generate_row_classes' must be a package name/,                                                         "A namespace that is not a package name croaks");
    like(dies { orm(generate_row_classes => {namespace => 'GenT::H', accessors => []}) }, qr/^'generate_row_classes' must be a package name/,                                                         "A reference for accessors croaks");
    like(dies { orm(generate_row_classes => 'Bad::') },                                   qr/^'generate_row_classes' must be a package name/,                                                         "So does a bad string");
    like(dies { orm(generate_row_classes => 1) },                                         qr/^'generate_row_classes' must be a package name/,                                                         "and a true value given as a flag");
    like(dies { orm(accessors            => 1) },                                         qr/accessors/,                                                                                              "The old top-level accessors argument croaks");
};

subtest inherit_accessors => sub {
    my $orm = orm(generate_row_classes => 'GenT::I', row_class => 'GenT::OptIn');
    ok(defined(&GenT::I::Users::name), "A generated class inherits qorm_accessors() from its parent, so accessors 0 does not turn them off");
    ok(!defined(&GenT::OptIn::name),   "and the shared parent gets none itself");
};

subtest default_row_class => sub {
    my $orm = orm(generate_row_classes => 'GenT::B', row_class => 'GenT::Base', row_classes => {orgs => 'GenT::Base'});
    is(classes_of($orm)->{orgs},  'GenT::B::Orgs',  "A table whose class is the ORM's row_class is not exclusive");
    is(classes_of($orm)->{users}, 'GenT::B::Users', "and tables on the ORM's row_class get a class");
    is(\@GenT::B::Orgs::ISA,      ['GenT::Base'],   "a subclass of the ORM's row_class");
};

# Runs before 'existing', which generates classes under DBIx::QuickORM::Test::RowNS.
subtest row_namespace => sub {
    my $orm = orm(
        generate_row_classes => 'GenT::F',
        row_namespace        => 'DBIx::QuickORM::Test::RowNS',
        row_classes          => {orgs => 'GenT::Own', tags => 'GenT::Shared', logs => 'GenT::Shared', user_posts => 'GenT::Shared'},
    );
    is(
        classes_of($orm),
        {
            users      => 'DBIx::QuickORM::Test::RowNS::Users',
            user_posts => 'DBIx::QuickORM::Test::RowNS::UserPosts',
            orgs       => 'GenT::Own',
            tags       => 'GenT::F::Tags',
            logs       => 'GenT::F::Logs',
        },
        "With both, a table keeps its own class, then takes the row_namespace class, then a generated one"
    );

    my $hashes = orm(generate_row_classes => 'GenT::F2', row_namespace => 'DBIx::QuickORM::Test::RowNS', row_class => undef, row_classes => {user_posts => undef});
    is(classes_of($hashes)->{users},                  'DBIx::QuickORM::Test::RowNS::Users', "With row_class => undef, a table still takes its row_namespace class");
    is(classes_of($hashes)->{user_posts},             undef,                                "but not when row_classes gives it undef");
    is(classes_of($hashes)->{orgs},                   undef,                                "and a table with no row_namespace class gets no generated one");
    is(ref($hashes->insert(users => {name => 'Hy'})), 'DBIx::QuickORM::Test::RowNS::Users', "Rows use the row_namespace class");
};

subtest existing => sub {
    my $orm = orm(generate_row_classes => 'DBIx::QuickORM::Test::RowNS');
    is(classes_of($orm)->{users},                 'DBIx::QuickORM::Test::RowNS::Users',     "A class file under the namespace is loaded and used");
    is(classes_of($orm)->{user_posts},            'DBIx::QuickORM::Test::RowNS::UserPosts', "for each table that has one");
    is(\@DBIx::QuickORM::Test::RowNS::Users::ISA, ['DBIx::QuickORM::Row'],                  "and is not changed");
    is(classes_of($orm)->{orgs},                  'DBIx::QuickORM::Test::RowNS::Orgs',      "A table with no class file gets a generated one");
};

{

    package GenT::J::Users;
    sub new { my $class = shift; bless {@_}, $class }
}

subtest hand_written => sub {
    my $orm = orm(generate_row_classes => 'GenT::J');
    is(classes_of($orm)->{users}, 'GenT::J::Users', "A class at the generated name that no ORM created is used");
    ok(!GenT::J::Users->isa('DBIx::QuickORM::Row') && !GenT::J::Users->can('qorm_single_table'), "as it is, with nothing added");
    is(ref($orm->insert(users => {name => 'Jo'})), 'GenT::J::Users', "for its rows too");
};

subtest undef_class => sub {
    my $orm = orm(generate_row_classes => 'GenT::C', row_classes => {logs => undef});
    is(classes_of($orm)->{logs}, undef, "A table whose row class is undef gets no class");
    ok(!GenT::C::Logs->can('new'), "and no class is created for it");

    my $none = orm(generate_row_classes => 'GenT::C2', row_class => undef);
    is([grep { defined } values %{classes_of($none)}], [], "With row_class => undef, no table gets a class");
};

subtest row_class_name => sub {
    my $warnings = warnings {
        my $orm = orm(generate_row_classes => 'GenT::D', row_class_name => sub { $_[0] eq 'users' ? 'Person' : $_[0] eq 'orgs' ? 'Bad::Part' : undef });
        is(classes_of($orm)->{users}, 'GenT::D::Person', "row_class_name names the generated class");
        is(classes_of($orm)->{tags},  undef,             "A table it gives undef keeps its class");
    };
    is($warnings, [match qr/^'generate_row_classes' skips the table 'orgs': 'Bad::Part' is not a valid class name part/], "An invalid name part warns, naming generate_row_classes");
};

subtest two_orms => sub {
    my $one = orm(generate_row_classes => 'GenT::E');
    my $two = orm(generate_row_classes => 'GenT::E');
    is(classes_of($two)->{users},                  'GenT::E::Users', "A second ORM with the same settings reuses the class the first generated");
    is(ref($two->insert(users => {name => 'Bo'})), 'GenT::E::Users', "for its rows too");

    like(
        dies { orm(generate_row_classes => 'GenT::E', row_class => 'GenT::Base') },
        qr/^'generate_row_classes' gives the table 'logs' the row class 'GenT::E::Logs', which an earlier ORM created with the parent 'DBIx::QuickORM::Row' and accessors 0\. This ORM needs the parent 'GenT::Base' and accessors 0/,
        "Another parent croaks"
    );
    like(
        dies { orm(generate_row_classes => {namespace => 'GenT::E', accessors => 1}) },
        qr/which an earlier ORM created with the parent 'DBIx::QuickORM::Row' and accessors 0\. This ORM needs the parent 'DBIx::QuickORM::Row' and accessors 1/,
        "Another accessors setting croaks"
    );
};

subtest connect_later_and_clone => sub {
    my $file = File::Temp->new(SUFFIX => '.sqlite', EXLOCK => 0);
    my $db   = DBI->connect("dbi:SQLite:dbname=$file", '', '', {RaiseError => 1});
    $db->do($_) for @{dbh()->selectcol_arrayref("SELECT sql FROM sqlite_master WHERE type = 'table'")};
    my @creds = (credentials => {dsn => "dbi:SQLite:dbname=$file"});

    my $orm = DBIx::QuickORM->new(@creds, connect_to => undef, generate_row_classes => {namespace => 'GenT::Later', accessors => 1});
    my $ns  = $orm->generate_row_classes->{namespace};
    ok(!"${ns}::Users"->can('new'), "With connect_to => undef, no class is generated before connect()");
    $orm->connect;
    is(classes_of($orm)->{users}, "${ns}::Users", "connect() generates the classes");
    my $ann = $orm->insert(users => {name => 'Ann'});
    is($ann->name, 'Ann', "and installs the accessors");

    my $scans = 0;
    my $scan  = \&DBIx::QuickORM::Dialect::scan;
    no warnings 'redefine';
    local *DBIx::QuickORM::Dialect::scan = sub { $scans++; $scan->(@_) };

    my $clone = $orm->clone;
    is($clone->generate_row_classes, {namespace => $ns, accessors => 1}, "A clone keeps the original's namespace");
    $clone->connect;
    is(classes_of($clone)->{users},        "${ns}::Users", "and its first connect() reuses the generated classes");
    is($scans,                             0,              "with the original's scan from the cache");
    is($clone->handle('users')->one->name, 'Ann',          "whose accessors work on the clone's rows");
};

done_testing;
