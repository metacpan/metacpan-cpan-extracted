# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test;
use DBIx::QuickORM::Value qw/sql/;

# An id object that deflates itself to the value it holds.
package My::Test::Id {
    sub new          { my ($class, $v)      = @_; bless {v => $v}, $class }
    sub qorm_deflate { my ($self,  %params) = @_; $self->{v} }
}

my @U = map { "0190a6e8-1d2c-7c3b-9f00-00000000000$_" } 1 .. 4;

my %DDL = (
    PostgreSQL => {uuid => 'UUID',     bin => 'BYTEA'},
    SQLite     => {uuid => 'CHAR(36)', bin => 'BINARY(16)'},
    DuckDB     => {uuid => 'UUID',     bin => 'BLOB'},
    MariaDB    => {uuid => 'CHAR(36)', bin => 'BINARY(16)'},
    MySQL      => {uuid => 'CHAR(36)', bin => 'BINARY(16)'},
);

sub bytes { pack('H*', $_[0] =~ s/-//gr) }

do_for_all_dbs {
    my ($db, $set) = @_;
    my %ddl = %{$DDL{$set->{family}}};

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE runs (id INTEGER NOT NULL PRIMARY KEY, run_uuid $ddl{bin} NOT NULL, ident $ddl{uuid}, name VARCHAR(20))");
    $dbh->do("CREATE TABLE jobs (id INTEGER NOT NULL PRIMARY KEY, run_uuid $ddl{bin} NOT NULL, name VARCHAR(20))");

    my $orm = DBIx::QuickORM->new(
        dbh       => $dbh,
        row_class => undef,
        types     => {runs => {run_uuid => 'UUID', ident => 'UUID'}, jobs => {run_uuid => 'UUID'}},
    );

    $orm->insert(runs => {id => $_, run_uuid => $U[$_ - 1], ident => uc $U[$_ - 1], name => "r$_"}) for 1 .. 4;
    $orm->insert(jobs => {id => $_, run_uuid => $U[($_ - 1) % 4], name => "j$_"}) for 1 .. 8;

    my $ids = sub { [map { $_->{id} } $_[0]->order_by('id')->all] };

    subtest arrays => sub {
        my $h = $orm->handle('runs');
        is($ids->($h->where({id => [1, 3]})),               [1, 3],   "An arrayref of values is IN");
        is($ids->($h->where({id => [1, 3]})->arrays_as_or), [1, 3],   "and an OR chain matches the same rows");
        is($ids->($h->where({run_uuid => [@U[1, 2]]})),     [2, 3],   "UUID strings are deflated inside an IN");
        is($ids->($h->where({id => [1, undef]})),           [1],      "undef in the list adds IS NULL");
        is($ids->($h->where({id => [1 .. 600]})),           [1 .. 4], "A long list is one IN, under any expression depth limit");
        is($h->where({id => [2, 4]})->count,                2,        "count");
    };

    subtest subqueries => sub {
        my $sub = $orm->handle('runs')->fields(['run_uuid'])->where({run_uuid => [@U[0, 1]]});
        is($ids->($orm->handle('jobs')->where({run_uuid => $sub})),                            [1, 2, 5, 6], "A handle as a where() value is a subquery, its binary binds deflated through its own fields");
        is($ids->($orm->handle('jobs')->where({run_uuid => {-not_in => $sub}})),               [3, 4, 7, 8], "-not_in");
        is($ids->($orm->handle('jobs')->where({run_uuid => {'=' => $sub->where({id => 3})}})), [3, 7],       "a scalar subquery under '='");
        is($ids->($orm->handle('jobs')->where({run_uuid => $sub, name => 'j5'})),              [5],          "beside other conditions, binds in order");

        my $gone = $orm->handle('jobs')->where({run_uuid => $orm->handle('runs')->fields(['run_uuid'])->where({name => 'r4'})})->delete;
        is($gone,                        2,                "A bulk delete takes a subquery");
        is($ids->($orm->handle('jobs')), [1 .. 3, 5 .. 7], "and deleted the matching rows");

        ok(dies { $orm->handle('jobs')->where({run_uuid => $orm->handle('runs')})->all }, "The database refuses a subquery of the wrong shape");
    };

    subtest injection_guard => sub {
        like(dies { $orm->handle('runs')->where({name => {'; DELETE FROM runs' => 1}})->all }, qr/Possible SQL injection attempt/, "An operator holding ';' croaks");
        is($orm->handle('runs')->count, 4, "and nothing ran");
    };

    subtest uuid_lower_case => sub {
        is([map { $_->[0] } @{$dbh->selectall_arrayref('SELECT ident FROM runs ORDER BY id')}], [@U], "Text UUIDs are stored in lower case");
        is($ids->($orm->handle('runs')->where({ident => uc $U[2]})),                            [3],  "and an upper-case query value finds them");
    };

    subtest qorm_deflate => sub {
        my $id = My::Test::Id->new(9);
        $orm->insert(jobs => {id => $id, run_uuid => My::Test::Id->new(bytes($U[0])), name => My::Test::Id->new('j9')});
        is($ids->($orm->handle('jobs')->where({id => $id})),                              [9],    "Inserts and where() values deflate the object");
        is($ids->($orm->handle('jobs')->where(sql('name = ?', My::Test::Id->new('j9')))), [9],    "and so do sql() binds");
        is($ids->($orm->handle('jobs')->where({id => [My::Test::Id->new(9), 1]})),        [1, 9], "and objects inside an IN");

        $orm->handle('jobs')->where({id => $id})->update({name => My::Test::Id->new('j9b')});
        is($orm->handle('jobs')->where({name => 'j9b'})->count, 1, "A bulk update deflates it");

        like(
            dies { $orm->insert(jobs => {id => 10, run_uuid => My::Test::Id->new($U[0])}) },
            qr/^The value from My::Test::Id->qorm_deflate\(\) does not fit the field 'run_uuid' of 'jobs'/,
            "A text UUID for a binary field croaks",
        );
        is($orm->handle('jobs')->where({id => 10})->count, 0, "and nothing was inserted");
    };
};

done_testing;
