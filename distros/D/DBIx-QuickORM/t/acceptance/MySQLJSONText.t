# Test origin: AI
use Test2::Require::AuthorTesting;
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test qw/do_for_all_dbs db_sets/;

# MySQL sends JSON values with the binary character set, so DBD::MariaDB returns them as UTF-8 bytes. The dialect
# decodes them, so every read sees characters. MariaDB's JSON is a LONGTEXT, and runs here to show nothing changes.
my %family = map { $_->{name} => $_->{family} } grep { $_->{family} eq 'MySQL' || $_->{family} eq 'MariaDB' } db_sets();
skip_all "No MySQL or MariaDB database set selected" unless %family;
local $ENV{QORM_TEST_SETS} = join ',' => sort keys %family;

do_for_all_dbs {
    my $db  = shift;
    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE notes (id INTEGER PRIMARY KEY AUTO_INCREMENT, body JSON, label TEXT, blob_data BLOB)");

    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, types => {notes => {body => undef}});    # body untyped
    my $raw = qq/{"name":"Zo\x{eb}"}/;
    my $row = $orm->insert(notes => {body => $raw, label => "Zo\x{eb}", blob_data => "\xC3\xAB"});
    $row->refresh;

    my $json = qr/^\{"name": ?"Zo\x{eb}"\}$/;    # MySQL writes its own spacing
    like($row->raw_field('body'), $json, "raw_field() gives the JSON as characters");
    like($row->field('body'),     $json, "so does an untyped JSON field");
    is($row->field('label'),    "Zo\x{eb}", "other text is unchanged");
    is($row->field('blob_data'), "\xC3\xAB", "binary stays bytes");
    ok(!utf8::is_utf8($row->field('blob_data')), "with no UTF-8 flag");

    my $data = $orm->handle('notes')->data_only->first;
    like($data->{body}, $json, "row data holds characters");

    my $name = $orm->handle('notes')->fields({name => \"JSON_UNQUOTE(JSON_EXTRACT(body, '\$.name'))", doc => \"JSON_EXTRACT(body, '\$.name')"})->first;
    is($name->field('name'), "Zo\x{eb}",   "a JSON function's text result is characters");
    is($name->field('doc'),  qq/"Zo\x{eb}"/, "a JSON function's JSON result is characters");

    my $typed = DBIx::QuickORM->new(connect => sub { $db->connect }, types => {notes => {body => 'JSON'}});
    is($typed->handle('notes')->first->field('body'), {name => "Zo\x{eb}"}, "the JSON type still decodes it");
};

done_testing;
