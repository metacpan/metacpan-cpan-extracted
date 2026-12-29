# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DateTime;
use DBIx::QuickORM;
use DBIx::QuickORM::Test;
use DBIx::QuickORM::Value qw/inflated/;

# Appends '~' on write, and leaves query values alone (the role's default).
package My::Test::Tilde {
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';
    sub inflate     { $_[1] }
    sub deflate     { "$_[1]~" }
    sub is_inflated { 1 }
}

# Appends '!' when it deflates, and calls a value ending in '!' deflated already. Deflates query values.
package My::Test::Bang {
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';
    sub inflate            { $_[1] }
    sub deflate            { "$_[1]!" }
    sub is_inflated        { $_[1] =~ m/!\z/ ? 0 : 1 }
    sub deflate_in_queries { 1 }
}

my @U = (
    '0190a6e8-1d2c-7c3b-9f00-000000000001',
    '0190a6e8-1d2c-7c3b-9f00-000000000002',
    '0190a6e8-1d2c-7c3b-9f00-000000000003',
    '0190a6e8-1d2c-7c3b-9f00-000000000004',
);

my %DDL = (
    PostgreSQL => {uuid => 'UUID',     bin => 'BYTEA',      ts => 'TIMESTAMP'},
    SQLite     => {uuid => 'UUID',     bin => 'BINARY(16)', ts => 'DATETIME'},
    DuckDB     => {uuid => 'UUID',     bin => 'BLOB',       ts => 'TIMESTAMP'},
    MariaDB    => {uuid => 'UUID',     bin => 'BINARY(16)', ts => 'DATETIME(6)'},
    MySQL      => {uuid => 'CHAR(36)', bin => 'BINARY(16)', ts => 'DATETIME(6)'},
);

sub dt { DateTime->new(year => 2024, month => $_[0], day => 1, hour => 10) }

do_for_all_dbs {
    my ($db, $set) = @_;
    my $family = $set->{family};
    my %ddl    = %{$DDL{$family}};

    my $dbh = $db->connect;
    $ddl{uuid} = 'CHAR(36)' if $family eq 'MariaDB' && ($dbh->{mariadb_serverversion} // $dbh->{mysql_serverversion}) < 100700;    # UUID arrived in 10.7

    $dbh->do(<<"    EOT");
        CREATE TABLE qd (
            id         INTEGER NOT NULL PRIMARY KEY,
            bin_uuid   $ddl{bin},
            ident      $ddl{uuid},
            happened   $ddl{ts},
            day        DATE,
            email      VARCHAR(40),
            tag        VARCHAR(40),
            extra_json TEXT
        )
    EOT

    my $orm = DBIx::QuickORM->new(
        dbh   => $dbh,
        types => {
            qd => {
                bin_uuid   => 'UUID',
                ident      => 'UUID',
                email      => '+My::Test::Tilde',
                tag        => '+My::Test::Bang',
                extra_json => 'JSON',
            },
        },
    );

    for my $i (1 .. 3) {
        $orm->insert(
            qd => {
                id         => $i,
                bin_uuid   => $U[$i - 1],
                ident      => $U[$i - 1],
                happened   => dt($i * 4 - 3),
                day        => dt($i * 4 - 3),
                email      => "user$i",
                tag        => "t$i",
                extra_json => qq/{"n":$i}/,
            },
        );
    }
    $orm->insert(qd => {id => 4});
    $orm->clear_cache;

    my $h     = $orm->handle('qd');
    my $count = sub { $h->where($_[0])->count };
    my $ids   = sub { [map { $_->field('id') } $h->where($_[0])->order_by('id')->all] };

    subtest uuid => sub {
        is(length($dbh->selectrow_array('SELECT bin_uuid FROM qd WHERE id = 1')), 16, "The binary column holds 16 bytes");

        is($ids->({bin_uuid => $U[0]}),    [1], "A UUID string matches its 16 bytes (=)");
        is($ids->({bin_uuid => uc $U[0]}), [1], "in upper case too");
        my $bytes = pack('H*', $U[1] =~ s/-//gr);
        is($ids->({bin_uuid => $bytes}),                  [2],    "16 bytes are sent as given");
        is($ids->({bin_uuid => {'!=' => $U[0]}}),         [2, 3], "!=");
        is($ids->({bin_uuid => {-in => [$U[0], $U[2]]}}), [1, 3], "IN");
        is($ids->({bin_uuid => {-not_in => [$U[0]]}}),    [2, 3], "NOT IN");
        is($ids->({bin_uuid => [$U[1], $U[2]]}),          [2, 3], "a list of values");
        is($ids->({bin_uuid => undef}),                   [4],    "undef is NULL");
        is($ids->({ident    => $U[2]}),                   [3],    "A text or native uuid column matches the string");

        is(
            $ids->({-or => [{bin_uuid => $U[0]}, {-and => [{ident => $U[2]}, {bin_uuid => {'!=' => $U[1]}}]}]}),
            [1, 3],
            "-and and -or nesting",
        );

        is($h->where({bin_uuid => $U[2]})->delete, 1, "delete deflates its where");
        $orm->insert(
            qd => {
                id         => 3,
                bin_uuid   => $U[2],
                ident      => $U[2],
                happened   => dt(9),
                day        => dt(9),
                email      => 'user3',
                tag        => 't3',
                extra_json => '{"n":3}',
            }
        );
    };

    subtest datetime => sub {
        is($ids->({happened => dt(1)}),                        [1],    "A DateTime matches (=)");
        is($ids->({happened => {'<' => dt(3)}}),               [1],    "<");
        is($ids->({happened => {'>' => dt(3)}}),               [2, 3], ">");
        is($ids->({happened => {'!=' => dt(5)}}),              [1, 3], "!=");
        is($ids->({happened => {-in => [dt(1), dt(9)]}}),      [1, 3], "IN");
        is($ids->({happened => {-not_in => [dt(1), dt(9)]}}),  [2],    "NOT IN");
        is($ids->({day      => dt(5)}),                        [2],    "A DateTime on a date column");
        is($ids->({day      => '2024-05-01'}),                 [2],    "A plain date string is sent as given");
        is($ids->({happened => {'>=' => '2024-05-01 00:00:00'}}), [2, 3], "and a plain timestamp string");

        my $lazy = $h->where({id => 2})->first->field('happened');
        isa_ok($lazy, ['DBIx::QuickORM::Type::DateTime::Lazy'], "A read gives a lazy value");
        is($ids->({happened => $lazy}), [2], "which matches when given back");

    };

    subtest having => sub {
        my @rows = $h->group_by('bin_uuid')->fields({bin_uuid => 'bin_uuid', n => [count => '*']})->having({bin_uuid => $U[1]})->all;
        is(scalar(@rows), 1, "having() deflates a grouped field's value");
    };

    subtest custom_types => sub {
        is($dbh->selectrow_array('SELECT email FROM qd WHERE id = 1'), 'user1~', "The type deflates on write");
        is($count->({email => 'user1'}),           0, "A type without deflate_in_queries sends the where value as given");
        is($count->({email => 'user1~'}),          1, "so only the stored form matches");
        is($count->({email => inflated('user1')}), 1, "inflated() still deflates it");

        is($dbh->selectrow_array('SELECT tag FROM qd WHERE id = 1'), 't1!', "A type with deflate_in_queries deflates on write");
        is($ids->({tag => 't1'}),                [1], "and in a where");
        is($ids->({tag => {-in => ['t1', 't2']}}), [1, 2], "in a list too");
    };

    subtest json => sub {
        ok(!DBIx::QuickORM::Type::JSON->deflate_in_queries, "JSON does not deflate query values");
        is($ids->({extra_json => '{"n":2}'}), [2], "JSON text in a where is sent as given");
    };

    subtest handle_update => sub {
        is($h->where({bin_uuid => $U[0]})->update({bin_uuid => $U[3], tag => 'new', happened => dt(2)}), 1, "update deflates its values and its where");
        is($dbh->selectrow_array('SELECT tag FROM qd WHERE id = 1'), 'new!', "each value is deflated once");
        is($ids->({bin_uuid => $U[3]}), [1], "the new UUID is stored as bytes");
        is($ids->({happened => dt(2)}), [1], "the new DateTime is stored");
    };
};

done_testing;
