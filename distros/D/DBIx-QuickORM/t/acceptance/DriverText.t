# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs/;

# Tests text outside ASCII where a driver may treat it as bytes: schema statements, objects, errors, binary fields.
# DBD::mysql needs help in each one, and all the drivers must agree.

BEGIN { $INC{"DriverText/$_.pm"} = 1 for qw/ORM Menu/ }

package DriverText::Menu {
    use DBIx::QuickORM::DSL ':table';
    table menu => schema {
        column 'id'          => {db_type => 'integer',     primary_key => 1};
        column "pr\x{e9}nom" => {db_type => 'varchar(20)', default     => "\x{e9}t\x{e9}"};
        column 'label'       => {db_type => 'varchar(20)'};
        column 'raw'         => {db_type => {postgresql => 'bytea', any => 'blob'}};
        unique 'label';
    };
}

package DriverText::ORM {
    use DBIx::QuickORM::DSL ':orm';
    orm { tables ['DriverText::Menu'] };
}

package DriverText::String {
    use overload '""' => sub { $_[0]->{text} }, fallback => 1;
}

do_for_all_dbs {
    my ($db, $set) = @_;
    my $via_mysql = ($set->{dbd} // '') eq 'DBD::mysql';

    # A handle whose session starts as latin1, as an older MySQL client library starts every session.
    my $latin1 = sub { $db->connect(undef, AutoCommit => 1, RaiseError => 1, $via_mysql ? (mysql_enable_utf8 => 0) : ()) };
    my $built  = DriverText::ORM->new(connect => $latin1, build_schema => 1);
    is([sort keys %{$built->db_map->table_ref('menu')->{fields}}], ['id', 'label', "pr\x{e9}nom", 'raw'], "new() with build_schema keeps a Latin-1 name");
    $built->do('DROP TABLE menu');
    DriverText::ORM->build_schema(dbh => $latin1->());

    my $orm = DriverText::ORM->new(connect => sub { $db->connect(undef, AutoCommit => 1, RaiseError => 1, PrintError => 0) });
    my $row = $orm->insert(menu => {id => 1, label => "ob\x{e9}", raw => "\xC3\xA9"});
    $row->refresh;
    is($row->field("pr\x{e9}nom"), "\x{e9}t\x{e9}", "Schema statements keep a Latin-1 name and default");
    is($row->field('label'),       "ob\x{e9}",      "Latin-1 text is stored");
    is($row->field('raw'),         "\xC3\xA9",      "Bytes that are also valid UTF-8 stay bytes");

    my @binds = (bless({text => "new\x{e9}"}, 'DriverText::String'), 1);
    $orm->do('UPDATE menu SET label = ? WHERE id = ?', \@binds);
    $row->refresh;
    is($row->field('label'), "new\x{e9}", "An object bound to the user's own SQL is stored as its string");
    ref_ok($binds[0], 'HASH', "The caller's array still holds the object");

    $orm->temp_table(name => "tmp\x{e9}", {id => {db_type => 'integer'}, "v\x{e9}" => {db_type => 'varchar(20)'}});
    $orm->insert_many("tmp\x{e9}" => [{id => 1, "v\x{e9}" => "caf\x{e9}"}]);
    is([map { $_->field("v\x{e9}") } $orm->handle("tmp\x{e9}")->all], ["caf\x{e9}"], "A temporary table can have Latin-1 names");

    my $unknown = dies { $orm->do("SELECT r\x{e9}el FROM menu") };
    like($unknown->errstr,  qr/r\x{e9}el/, "The driver's error text is characters");
    like($unknown->message, qr/r\x{e9}el/, "and so is DBI's message");

    if ($set->{family} =~ m/^(?:MySQL|MariaDB)$/) {
        my $err = dies { $orm->insert(menu => {id => 4, label => "new\x{e9}"}) };
        like($err->errstr,  qr/Duplicate entry 'new\x{e9}'/, "The driver's error text is characters");
        like($err->message, qr/Duplicate entry 'new\x{e9}'/, "and so is DBI's message");
        ok(dies { $orm->insert(menu => {id => 5, raw => "\x{263a}"}) }, "A wide character in a binary field dies");

        my $con = $orm->connection;
        my $txn = $con->txn;
        $con->dbh->disconnect;
        is(warnings { $orm->disconnect }, [], "Disconnecting after the handle was closed inside a transaction does not reconnect or warn");
    }
};

done_testing;
