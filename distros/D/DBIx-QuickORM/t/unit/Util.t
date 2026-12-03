# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Util qw/croak_at rethrow_at/;

my @frame = ('main', 'app.pl', 12);

subtest croak_at => sub {
    is(dies { croak_at(\@frame, "Bad value") }, "Bad value at app.pl line 12.\n", "The message ends at the frame's file and line");
};

subtest rethrow_at => sub {
    is(dies { rethrow_at(\@frame, 'go()', "Broke at Lib.pm line 40.\n") }, "Broke at Lib.pm line 40.\n    (from go() at app.pl line 12)\n", "A string error keeps its location and gains the call's");
    is(dies { rethrow_at(\@frame, 'go()', "Broke at app.pl line 12.\n") }, "Broke at app.pl line 12.\n", "An error already at the frame's line is rethrown as it is");

    my $obj = bless {}, 'My::Error';
    ref_is(dies { rethrow_at(\@frame, 'go()', $obj) }, $obj, "An exception object is rethrown as it is");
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
    for my $class (qw/DBIx::QuickORM DBIx::QuickORM::Handle DBIx::QuickORM::Connection DBIx::QuickORM::ORM DBIx::QuickORM::DSL DBIx::QuickORM::Dialect/) {
        eval "require $class; 1" or die $@;
        ok(!$class->can($_), "$class has no $_ method") for qw/croak_at rethrow_at is_marker is_sql load_class/;
    }
    ok(!DBIx::QuickORM::Handle->can('sql'), "Handle has no sql method");
};

subtest exports => sub {
    ok(!main->can('_croak_at'), "Nothing private is exported");
    like(dies { DBIx::QuickORM::Util->import('nope') }, qr/nope/, "Only croak_at and rethrow_at are exported");
};

done_testing;
