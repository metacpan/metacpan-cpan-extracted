# Test origin: AI
use Test2::V0;

use File::Path qw/make_path/;
use File::Temp qw/tempdir/;
use DBIx::QuickORM::Registry::Dialect;

my $R = 'DBIx::QuickORM::Registry::Dialect';
my $D = 'DBIx::QuickORM::Dialect';

# Runs code in a new perl, with this one's @INC, and returns its output. The code goes in a file, since double quotes do
# not survive on a Windows command line.
sub fresh_perl {
    my ($code) = @_;
    my $script = File::Temp->new(SUFFIX => '.pl');
    print $script $code;
    close($script) or die "Could not write $script: $!";
    open(my $fh, '-|', $^X, (map { "-I$_" } grep { !ref } @INC), "$script") or die "Could not run perl: $!";
    local $/;
    my $out = <$fh>;
    close($fh);
    return $out;
}

subtest lazy_core => sub {
    is(
        fresh_perl(q{use DBIx::QuickORM::Registry::Dialect; print scalar(grep { m{/Dialect/} } keys %INC), ' ', DBIx::QuickORM::Registry::Dialect->class_for_name('postgresql')}),
        '0 DBIx::QuickORM::Dialect::PostgreSQL',
        "Loading the registry loads no dialect, and the first lookup loads the core dialects",
    );
    is(
        fresh_perl(q{use DBIx::QuickORM::Dialect::PostgreSQL; print join ',' => DBIx::QuickORM::Registry::Dialect->dialect_keys}),
        'any,any_mysql,duckdb,exasol,firebird,mariadb,mysql,oracle,postgresql,sqlite,sqlserver',
        "Loading one dialect, then looking up, sees every core key",
    );
    is(
        fresh_perl(q{use DBIx::QuickORM::Dialect::MariaDB; print DBIx::QuickORM::Registry::Dialect->class_for_driver('SQLite')}),
        'DBIx::QuickORM::Dialect::SQLite',
        "Loading MariaDB first works too",
    );
    is(
        fresh_perl(q{package My::Fresh; use parent 'DBIx::QuickORM::Dialect'; DBIx::QuickORM::Registry::Dialect->register(); print $INC{'DBIx/QuickORM/Dialect/SQLite.pm'} ? 'loaded' : 'not loaded'}),
        'loaded',
        "Registering a dialect of your own loads the core dialects first",
    );
    like(
        fresh_perl(q{package My::SQLite; use parent 'DBIx::QuickORM::Dialect'; sub name { 'SQLite' } eval { DBIx::QuickORM::Registry::Dialect->register() }; print $@; print DBIx::QuickORM::Registry::Dialect->class_for_name('sqlite')}),
        qr{cannot register the name 'sqlite', which DBIx::QuickORM::Dialect::SQLite already registered.*DBIx::QuickORM::Dialect::SQLite\z}s,
        "so a name of a core dialect is refused even before any lookup, and the core dialect still works",
    );
    is(
        fresh_perl(q{use DBIx::QuickORM::Registry::Dialect; my $R = 'DBIx::QuickORM::Registry::Dialect'; $R->load_core_dialects; delete $INC{'DBIx/QuickORM/Dialect/SQLite.pm'}; $R->load_core_dialects; print exists($INC{'DBIx/QuickORM/Dialect/SQLite.pm'}) ? 'loaded again' : 'not loaded again'}),
        'not loaded again',
        "A second call to load_core_dialects() does nothing",
    );

    # A broken copy of a core dialect, found first in @INC, makes loading fail.
    my $lib = tempdir(CLEANUP => 1);
    make_path("$lib/DBIx/QuickORM/Dialect");
    open(my $fh, '>', "$lib/DBIx/QuickORM/Dialect/SQLite.pm") or die "$lib/DBIx/QuickORM/Dialect/SQLite.pm: $!";
    print $fh qq{die "broken dialect\\n";\n};
    close($fh);
    my $out = fresh_perl(qq{BEGIN { unshift \@INC => '$lib' } use DBIx::QuickORM::Registry::Dialect; my \$R = 'DBIx::QuickORM::Registry::Dialect'; for (1, 2) { print eval { \$R->load_core_dialects; 1 } ? "lived\\n" : "died: " . (split /\\n/ => \$@)[0] . "\\n" }});
    is(
        [split /\n/ => $out],
        ['died: broken dialect', match(qr/^died: /)],
        "If loading fails, load_core_dialects() dies, and the next call tries to load the core dialects again",
    );
};

subtest lookups => sub {
    is($R->class_for_name('PostgreSQL'),           'DBIx::QuickORM::Dialect::PostgreSQL', "A name in any case");
    is($R->class_for_driver('Pg'),                 'DBIx::QuickORM::Dialect::PostgreSQL', "A driver");
    is($R->class_for_odbc('Microsoft SQL Server'), 'DBIx::QuickORM::Dialect::SQLServer',  "An ODBC name");
    is($R->class_for_name('no_such'),              undef,                                 "undef for an unknown name");
    is($R->class_for_name(undef),                  undef,                                 "or none");

    # The one test that names every core dialect key. Add a new core dialect's key here.
    is([$R->dialect_keys], [qw/any any_mysql duckdb exasol firebird mariadb mysql oracle postgresql sqlite sqlserver/], "The core dialects register their keys");
    is([$R->_names],       [qw/duckdb exasol firebird mariadb mysql oracle postgresql sqlite sqlserver/],               "and their names");
    is([$R->_drivers],     [qw/DuckDB Exasol Firebird MariaDB Oracle Pg SQLite mysql/],                                 "and their drivers");
    is([$R->_odbc_names],  ['EXASolution', 'Microsoft SQL Server'],                                                     "and their ODBC names");
};

# The registry is process-wide, so these dialect classes have names no other test uses.
{

    package Test::RegistryT::Zork;
    use parent -norequire, 'DBIx::QuickORM::Dialect';

    sub _dialect_and_facts { ($_[0], server_version => 1) }

    package Test::RegistryT::Shared;
    use parent -norequire, 'DBIx::QuickORM::Dialect';

    sub db_type_keys { ('shared', 'any_mysql', 'any') }

    package Test::RegistryT::Caller;
    use parent -norequire, 'DBIx::QuickORM::Dialect';

    sub add_self { DBIx::QuickORM::Registry::Dialect->register(drivers => ['Callerdrv']) }

    package Test::RegistryT::Greedy;
    use parent -norequire, 'DBIx::QuickORM::Dialect';

    package Test::RegistryT::Other::SQLite;
    use parent -norequire, 'DBIx::QuickORM::Dialect';
}

subtest register => sub {
    my $zork = 'Test::RegistryT::Zork';
    my $mock = mock {} => (add => [get_info => sub { $_[1] == 17 ? 'Zork DB' : undef }]);
    like(dies { $R->dialect_pairs('t', [zork => 'x']) },        qr/t got 'zork', which is not a dialect \(any, .*\)\. If it is the key of a dialect of your own, load that dialect's module first at /, "A key is refused before its dialect registers");
    like(dies { $D->for_name('zork') },                         qr/Unknown dialect 'zork'/,                                                                                                             "and so is its name");
    like(dies { $D->for_dbh({Driver => {Name => 'Zorkdrv'}}) }, qr/Unsupported database driver 'DBD::Zorkdrv'/,                                                                                         "and its driver");
    like(dies { $D->_odbc_dialect($mock) },                     qr/DBD::ODBC reaches 'Zork DB'/,                                                                                                        "and its ODBC name");

    is($R->register(package => $zork, drivers => ['Zorkdrv'], odbc => ['Zork DB']), undef, "A dialect registers");
    ok($R->dialect_pairs('t', [zork => 'x']), "Its key is then accepted");
    is($R->class_for_name('ZORK'),      $zork, "class_for_name() finds it by its lower case name");
    is($R->class_for_driver('Zorkdrv'), $zork, "class_for_driver() by its driver");
    is($R->class_for_odbc('Zork DB'),   $zork, "class_for_odbc() by its ODBC name");
    isa_ok($D->for_name('ZORK'),                         [$zork], "for_name() builds it");
    isa_ok($D->for_dbh({Driver => {Name => 'Zorkdrv'}}), [$zork], "and so does for_dbh()");
    is($D->_odbc_dialect($mock), $zork, "for an ODBC handle too");
    ok(lives { $R->register(package => $zork, drivers => ['Zorkdrv']) }, "The same class may register again");

    ok(lives { $R->register(package => 'Test::RegistryT::Shared') }, "A key may be shared");
    is([grep { $_ eq 'any_mysql' } $R->dialect_keys], ['any_mysql'], "and is listed once");

    my $greedy = 'Test::RegistryT::Greedy';
    like(dies { $R->register(package => $greedy, drivers => ['Greedydrv', 'Pg']) }, qr/^Test::RegistryT::Greedy cannot register the driver 'Pg', which DBIx::QuickORM::Dialect::PostgreSQL already registered at /, "A second class cannot claim a driver");
    like(dies { $R->register(package => $greedy, odbc    => ['EXASolution']) },     qr/cannot register the ODBC name 'EXASolution', which DBIx::QuickORM::Dialect::Exasol already registered/,                      "or an ODBC name");
    like(dies { $R->register(package => 'Test::RegistryT::Other::SQLite') }, qr/cannot register the name 'sqlite', which DBIx::QuickORM::Dialect::SQLite already registered/, "or a name");
    is($R->class_for_driver('Greedydrv'), undef, "A refused registration records none of its claims");
    is($R->class_for_name('greedy'),      undef, "not even its name");
    like(dies { $R->register(package => $greedy, driver => ['Greedydrv']) }, qr/register\(\) got unknown argument\(s\): driver\. It takes: drivers, odbc, package at/, "An unknown argument croaks");

    ok(lives { Test::RegistryT::Caller->add_self }, "Without a package, register() takes the calling package");
    is($R->class_for_driver('Callerdrv'), 'Test::RegistryT::Caller', "and registers it");
    like(dies { $R->register(drivers => ['Greedydrv']) }, qr/^register\(\) got 'main', which is not a dialect class\. .* at \Q${\__FILE__}\E/, "A calling package that is not a dialect croaks");
};

subtest dialect_pairs => sub {
    is(
        [$R->dialect_pairs('t', [postgresql => 'a', after => 1, any => undef], options => ['after'])],
        [{postgresql => 'a', any => undef}, {after => 1}],
        "dialect_pairs() splits pairs from options"
    );
    like(dies { $R->dialect_pairs('t', []) },                            qr/t takes dialect => \$sql pairs, and got none/,                                                          "pairs are required");
    like(dies { $R->dialect_pairs('t', ['x']) },                         qr/t takes dialect => \$sql pairs at /,                                                                    "pairs only");
    like(dies { $R->dialect_pairs('t', [undef, 'x']) },                  qr/t got an undefined key/,                                                                                "a defined key");
    like(dies { $R->dialect_pairs('t', [no_such_db => 'x']) },           qr/t got 'no_such_db', which is not a dialect \(any, any_mysql, [^)]*\)\. If it is the key of a dialect /, "a known dialect key only");
    like(dies { $R->dialect_pairs('t', [nope => 1], options => ['a']) }, qr/t got 'nope', which is not a dialect \([^)]*\) or an option \(a\)\. /,                                  "naming the options too");
    like(dies { $R->dialect_pairs('t', [any => 'a', any => 'b']) },      qr/t has 'any' twice/,                                                                                     "each key once");
    like(
        dies {
            $R->dialect_pairs('t', [any => sub { }])
        },
        qr/the 'any' entry must be SQL/,
        "code only when allowed"
    );
    ok($R->dialect_pairs('t', [any => sub { }], code => 1), "and allowed when asked");
    like(dies { $R->dialect_pairs('t', [a => 1], options => ['a']) }, qr/t has only options and no SQL/, "at least one dialect");
};

done_testing;
