# Test origin: AI
use Test2::V0;

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Connection;
use DBIx::QuickORM::DSL();
use DBIx::QuickORM::Dialect::MySQL;
use DBIx::QuickORM::Dialect::SQLite;

# multi_statements without a database: its validation, the DSL keyword, when the Connection turns multi-statements
# on, what a failed check does under each setting, how _read_back() picks the batch, and the ORM's one warning.

sub orm { bless {@_}, 'DBIx::QuickORM' }
sub conn { bless {read_back => [qw/returning batch as_given/], @_}, 'DBIx::QuickORM::Connection' }

# A dialect object whose enable_multi_statements() passes or dies, counting the calls.
sub dialect {
    my ($class, $fails) = @_;
    my $calls = 0;
    my $mock  = mock $class => (override => [enable_multi_statements => sub { $calls++; die "refused\n" if $fails; 1 }]);
    return ($class->new, \$calls, $mock);
}

subtest validation => sub {
    ok(lives { orm(multi_statements => $_)->_check_args }, "'$_' is a valid value") for 1, 0, 'auto';

    my $shape = qr/'multi_statements' must be 1, 0, or 'auto'/;
    like(dies { orm(multi_statements => $_)->_check_args },    $shape, "'$_' croaks") for 2, 'yes', '';
    like(dies { orm(multi_statements => undef)->_check_args }, $shape, "and so does undef");
    like(dies { orm(multi_statements => [1])->_check_args },   $shape, "and a reference");

    my $c = conn();
    $c->_init_settings;
    is($c->multi_statements, 'auto', "A Connection defaults to 'auto'");
    like(dies { conn(multi_statements => 'on')->_init_settings }, $shape, "and checks the value it is given");
};

subtest dsl => sub {
    eval "package QMS::ORM; use DBIx::QuickORM::DSL qw/:orm/; orm { multi_statements 0 }; 1" or die $@;
    is(DBIx::QuickORM::DSL->orm_spec('QMS::ORM'), {multi_statements => 0}, "multi_statements in an orm block sets its spec");

    my $err = dies { eval "package QMS::Table; use DBIx::QuickORM::DSL qw/:orm/; orm { table t => sub { multi_statements 0 } }; 1" or die $@ };
    like($err, qr/'multi_statements' can only be used inside 'orm'/, "and croaks in a table sub");
};

subtest init_batch => sub {
    my ($mysql, $calls, $mock) = dialect('DBIx::QuickORM::Dialect::MySQL');

    my $c = conn(multi_statements => 'auto');
    $c->_init_batch($mysql, undef);
    is($$calls,          1,     "'auto' checks the connection");
    is($c->{batch},      1,     "and turns the batch on when the check passes");
    is($c->_batch_error, undef, "with no error kept");

    $c = conn(multi_statements => 0);
    $c->_init_batch($mysql, undef);
    is($$calls,     1,     "0 never checks");
    is($c->{batch}, undef, "and leaves the batch off");

    my ($sqlite, $sqlite_calls, $sqlite_mock) = dialect('DBIx::QuickORM::Dialect::SQLite');
    $c = conn(multi_statements => 1);
    $c->_init_batch($sqlite, undef);
    is($$sqlite_calls, 0,     "A dialect without the batch is never checked, even with 1");
    is($c->{batch},    undef, "and has no batch");
};

subtest failed_check => sub {
    my ($mysql, $calls, $mock) = dialect('DBIx::QuickORM::Dialect::MySQL', 1);

    my $c = conn(multi_statements => 'auto');
    ok(lives { $c->_init_batch($mysql, undef) }, "Under 'auto' a failed check is quiet");
    is($c->{batch},      undef,       "and the batch stays off");
    is($c->_batch_error, "refused\n", "The error is kept for the ORM's warning");

    like(
        dies { conn(multi_statements => 1)->_init_batch($mysql, undef) },
        qr/^Multi-statements could not be enabled on this connection\. DBD::MariaDB 1\.23 or later is needed, and some hosts and proxies \(such as Vitess and PlanetScale\) refuse them\. Pass multi_statements => 0 to DBIx::QuickORM->new\(\) to write without them, skipping the 'batch' entry of read_back\.\nThe error: refused\n/,
        "Under 1 a failed check croaks with the hint and the error",
    );
};

subtest read_back => sub {
    my $mysql = DBIx::QuickORM::Dialect::MySQL->new;
    my $c     = conn(dialect => $mysql, batch => 1);
    is($c->_read_back(insert => {name => 'posts', pk => ['id']}, {}, {}), 'batch', "With the batch on, a write with no RETURNING takes it by default");

    $c = conn(dialect => $mysql);
    is($c->_read_back(update_row => {name => 'posts', pk => ['id']}, {}, {}), 'as_given', "Without it, the default list falls to as_given");

    my $mariadb = mock {} => (add => [supports_returning_insert => sub { 1 }, supports_returning_update => sub { 0 }]);
    $c = conn(dialect => $mariadb, batch => 1);
    is($c->_read_back(insert     => {name => 'posts', pk => ['id']}, {}, {}), 'returning', "RETURNING wins where the dialect has it for the write");
    is($c->_read_back(update_row => {name => 'posts', pk => ['id']}, {}, {}), 'batch',     "and the batch covers the write it lacks");
};

subtest warning => sub {
    my $failed = conn(batch_error => "refused\n");
    my $passed = conn();

    my $o = orm(batch_warning => 1);
    is(warnings { $o->_warn_batch($passed) }, [], "A connection that passed the check does not warn");
    my $got = warnings { $o->_warn_batch($failed) };
    is(scalar(@$got), 1, "Not given, the first failed check warns");
    like($got->[0], qr/Multi-statements could not be enabled on this connection.*multi_statements => 'auto' to DBIx::QuickORM->new\(\) to fall back without this warning, or multi_statements => 0 so QuickORM never turns multi-statements on itself\.\nThe error: refused/s, "naming both ways to silence it, and the error");
    is($o->{batch_warning}, 0, "once per ORM");
};

done_testing;
