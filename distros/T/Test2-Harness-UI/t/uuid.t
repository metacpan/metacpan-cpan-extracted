# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBI qw/:sql_types/;
use UUID qw/parse/;

use Test2::Harness::UI::UUID qw/uuid_legacy_bin uuid_legacy_string uuid_lookup uuid_stored_forms/;
use Test2::Harness::UI::Test qw/do_for_all_dbs db_config/;

# MySQL's documented example: uuid_to_bin('6ccd780c-baba-1026-9564-5b8c656024db', true).
my $OLD = '6ccd780c-baba-1026-9564-5b8c656024db';
my $BIN = pack('H*', '1026baba6ccd780c95645b8c656024db');
my $NOW = '1026baba-6ccd-780c-9564-5b8c656024db';           # how the stored bytes read now

is(uuid_legacy_bin($OLD),    $BIN, "uuid_legacy_bin() matches uuid_to_bin(\$id, true)");
is(uuid_legacy_bin(uc $OLD), $BIN, "in either case");
is(uuid_legacy_string($BIN), $OLD, "uuid_legacy_string() reverses it");
like(dies { uuid_legacy_bin('nope') }, qr/'nope' is not a UUID/,           "uuid_legacy_bin() croaks if given a non-UUID");
like(dies { uuid_legacy_string('x') }, qr/A stored UUID must be 16 bytes/, "uuid_legacy_string() croaks if given bytes of the wrong length");

for my $id (
    map {
        sprintf('%08x-%04x-%04x-%04x-%012x', map { int rand(2**16) } 1 .. 5)
    } 1 .. 20
    )
{
    is(uuid_legacy_string(uuid_legacy_bin($id)), $id, "round trip $id");
}

subtest uuid_stored_forms => sub {
    my $v7 = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
    parse($v7,  my $v7_plain);
    parse($OLD, my $old_plain);

    is([uuid_stored_forms($v7)],     [$v7_plain, uuid_legacy_bin($v7)], "uuid_stored_forms() lists the plain bytes of a version 7 id first");
    is([uuid_stored_forms($OLD)],    [$BIN,      $old_plain],           "uuid_stored_forms() lists the legacy bytes of any other id first");
    is([uuid_stored_forms(uc $OLD)], [$BIN,      $old_plain],           "in either case");
    ok((grep { $_ eq $BIN } uuid_stored_forms($NOW)), "uuid_stored_forms() also returns the stored bytes for the spelling this release shows for an old row");
    like(dies { uuid_stored_forms('nope') }, qr/'nope' is not a UUID/, "uuid_stored_forms() croaks if given a non-UUID");
};

my %rows = ($NOW => 'row');
my @asked;
my $finder = sub { push @asked => $_[0]; $rows{$_[0]} };

is(uuid_lookup($NOW, 0, $finder), 'row', "uuid_lookup() finds a current id");
is(uuid_lookup($OLD, 0, $finder), undef, "an old id misses with legacy lookup off");
@asked = ();
is(uuid_lookup($OLD, 1, $finder), 'row',        "and is found with it on");
is(\@asked,                       [$OLD, $NOW], "trying the id as given first");
@asked = ();
is(uuid_lookup('a-name', 1, $finder), undef,      "A name is not retried");
is(\@asked,                           ['a-name'], "it was tried once");

do_for_all_dbs {
    my ($db, $set) = @_;

    my $config = db_config($db);
    require Test2::Harness::UI::ORM;
    Test2::Harness::UI::ORM->build_schema(credentials => {dsn => $config->dbi_dsn, user => $config->dbi_user, pass => $config->dbi_pass});
    my $orm = $config->orm;

    is($config->legacy_uuid_lookup, $set->{family} =~ m/^(?:MySQL|MariaDB)$/ ? 1 : 0, "legacy_uuid_lookup defaults by database");

    if ($set->{family} eq 'MySQL') {
        my ($bin) = $orm->connection->dbh->selectrow_array('SELECT uuid_to_bin(?, true)', undef, $OLD);
        is($bin, $BIN, "The server's uuid_to_bin(\$id, true) agrees");
    }

    # An old install stored a user under the legacy bytes of $OLD.
    my $user = $orm->insert(users => {user_id => $NOW, username => 'old'});
    is(uuid_lookup($OLD, 1, sub { $orm->find(users => $_[0]) })->field('username'), 'old', "An old id finds the row");
    is(uuid_lookup($OLD, 0, sub { $orm->find(users => $_[0]) }),                    undef, "unless legacy lookup is off");

    my $run_project = $orm->insert(projects => {name   => 'p'});
    my $run         = $orm->insert(runs     => {run_id => $NOW, user_id => $NOW, project_id => $run_project->field('project_id'), status => 'complete'});
    is($orm->vague_run_search(source => $OLD, legacy_uuid_lookup => 1)->field('run_id'), $NOW, "vague_run_search() takes an old run id");

    if ($set->{family} eq 'MySQL') {
        my $dbh = $orm->connection->dbh;
        my $v7  = $orm->insert(users => {username => 'new', role => 'user'})->field('user_id');

        # Raw SQL as the upgrade guide shows it, for a row an older release stored and one this release stored.
        for my $case (["an old row", $OLD, 'old'], ["a new row", $v7, 'new']) {
            my ($what, $id, $name) = @$case;

            my ($by_sql) = $dbh->selectrow_array('SELECT username FROM users WHERE user_id IN (UUID_TO_BIN(?), UUID_TO_BIN(?, 1))', undef, $id, $id);
            is($by_sql, $name, "IN (UUID_TO_BIN(?), UUID_TO_BIN(?, 1)) finds $what");

            my $sth = $dbh->prepare('SELECT username, BIN_TO_UUID(user_id) FROM users WHERE user_id IN (?, ?)');
            my @ids = uuid_stored_forms($id);
            $sth->bind_param($_ + 1, $ids[$_], SQL_BLOB) for 0, 1;
            $sth->execute;
            my ($by_forms, $shown) = $sth->fetchrow_array;
            is($by_forms, $name,                                                                    "uuid_stored_forms() finds $what");
            is($shown,    $orm->handle('users')->where({username => $name})->one->field('user_id'), "BIN_TO_UUID() shows the id the UI shows");
        }
    }
};

done_testing;
