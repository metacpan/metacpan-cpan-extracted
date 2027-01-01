# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Util qw/croak_at rethrow_at user_call/;

my @frame = ('main', 'app.pl', 12);

subtest croak_at => sub {
    is(dies { croak_at(\@frame, "Bad value") }, "Bad value at app.pl line 12.\n", "The message ends at the frame's file and line");
};

subtest rethrow_at => sub {
    is(dies { rethrow_at(\@frame, 'go()', "Broke at Lib.pm line 40.\n") }, "Broke at Lib.pm line 40.\n    (from go() at app.pl line 12)\n", "A string error keeps its location and gains the call's");
    is(dies { rethrow_at(\@frame, 'go()', "Broke at app.pl line 12.\n") }, "Broke at app.pl line 12.\n", "An error already at the frame's line is rethrown as it is");

    my $named = dies { rethrow_at(\@frame, 'go()', "Broke at Lib.pm line 40.\n") };
    is(dies { rethrow_at(\@frame, 'go()',    $named) }, $named,                                         "So is one that already names the same call");
    is(dies { rethrow_at(\@frame, 'outer()', $named) }, "$named    (from outer() at app.pl line 12)\n", "Another call on the same line is added");

    my $obj = bless {}, 'My::Error';
    ref_is(dies { rethrow_at(\@frame, 'go()', $obj) }, $obj, "An exception object is rethrown as it is");
};

{

    package DBIx::QuickORM::TestInner;
    sub call { DBIx::QuickORM::Util::user_call() }

    package DBIx::QuickORM;
    sub test_outer { DBIx::QuickORM::TestInner::call() }

    package My::Cache;
    sub test_forget { DBIx::QuickORM::test_outer() }

    package DBIx::QuickORMish;
    sub go { DBIx::QuickORM::test_outer() }
}

subtest user_call => sub {
    is(DBIx::QuickORM::test_outer(), [__PACKAGE__, __FILE__, __LINE__, 'DBIx::QuickORM::test_outer'], "The last call from outside the ORM, with the method called");
    is(DBIx::QuickORMish::go()->[0], 'DBIx::QuickORMish',                                             "A package whose name only starts the same is not the ORM");

    is(My::Cache::test_forget()->[0], 'My::Cache', "A class of the user's own counts");
    no warnings 'once';
    local *My::Cache::DOES = sub { $_[1] eq 'DBIx::QuickORM::Role::LookupTable' };
    is([@{My::Cache::test_forget()}[0, 3]], [__PACKAGE__, 'My::Cache::test_forget'], "unless it is a lookup table, which the ORM calls");
};

subtest markers => sub {
    require DBIx::QuickORM::Value;
    my $sql = DBIx::QuickORM::Value::sql('NOW()');
    my $raw = DBIx::QuickORM::Value::raw('x');
    is([map { DBIx::QuickORM::Util::is_marker($_) } $sql, $raw, 'x', undef, {}], [1, 1, 0, 0, 0], "is_marker is true only for value markers");
    is([map { DBIx::QuickORM::Util::is_sql($_) } $sql, $raw, 'x', undef], [1, 0, 0, 0], "is_sql is true only for sql() markers");
};

subtest load_class => sub {
    is(DBIx::QuickORM::Util::load_class('The JSON type', 'DBIx::QuickORM::Type::JSON'), 1, "Loads a class and returns true");
    like(dies { DBIx::QuickORM::Util::load_class('My plugin', 'No::Such::Plugin') }, qr/^My plugin could not be loaded: /, "Croaks for a missing module, naming what it loads");
    is(DBIx::QuickORM::Util::load_class('My plugin', 'No::Such::Plugin', 1), 0, "Unless missing_ok, which returns false");
};

subtest no_importer => sub {
    for my $class (qw/DBIx::QuickORM DBIx::QuickORM::Handle DBIx::QuickORM::Debug DBIx::QuickORM::Connection DBIx::QuickORM::ORM DBIx::QuickORM::DSL DBIx::QuickORM::Dialect/) {
        eval "require $class; 1" or die $@;
        ok(!$class->can($_), "$class has no $_ method") for qw/croak_at rethrow_at user_call is_marker is_sql load_class/;
    }
    ok(!DBIx::QuickORM::Handle->can('sql'), "Handle has no sql method");
};

subtest exports => sub {
    ok(!main->can('_croak_at'), "Nothing private is exported");
    like(dies { DBIx::QuickORM::Util->import('nope') }, qr/nope/, "Only croak_at and rethrow_at are exported");
};

done_testing;
