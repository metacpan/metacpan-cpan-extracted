# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use DBIx::QuickORM;

my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
$dbh->do("CREATE TABLE a (id INTEGER PRIMARY KEY, b1 INTEGER, b2 INTEGER)");
$dbh->do("CREATE TABLE b (id INTEGER PRIMARY KEY, code TEXT UNIQUE)");
$dbh->do("CREATE TABLE lone (id INTEGER PRIMARY KEY)");
$dbh->do("INSERT INTO b (id, code) VALUES (1, 'x'), (2, 'y')");
$dbh->do("INSERT INTO a (id, b1, b2) VALUES (1, 1, 2)");
$dbh->do("INSERT INTO lone (id) VALUES (1)");

my $orm = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, fks => {a => {b => [{b1 => 'id'}, {b2 => 'id'}]}});
my $row = $orm->refresh_row('a', {id => 1});

like(dies { $orm->follow_fk(a => $row, 'b') }, qr/^There is more than one foreign key between 'a' and 'b'\. Choose one with 'link': link => \{b1 => 'id'\} or link => \{b2 => 'id'\} at/, "Two keys without a link croak");
is($orm->follow_fk(a => $row, 'b', link => {b1 => 'id'})->only->{id}, 1, "a link chooses one");
is($orm->follow_fk(a => $row, 'b', link => {b2 => 'id'})->only->{id}, 2, "or the other");
like(dies { $orm->follow_fk(a => $row, 'b', link => {b1 => 'code'}) },  qr/^The link \(b1 => code\) matches no foreign key between 'a' and 'b'\. Use link => \{b1 => 'id'\} or link => \{b2 => 'id'\} at/, "A link that matches no key croaks");
like(dies { $orm->follow_fk(a => $row, 'b', link => []) },              qr/^'link' must be a hashref of field => field/,                                                                                   "link must be a hashref");
like(dies { $orm->follow_fk(a => $row, 'lone') },                       qr/^There is no foreign key between 'a' and 'lone'\. Name the linked fields with via => \{a field of 'a' => a field of 'lone'\}/,  "Tables without a key between them croak");
like(dies { $orm->follow_fk(a => $row, 'lone', link => {b1 => 'id'}) }, qr/^The link \(b1 => id\) matches no foreign key between 'a' and 'lone' at/,                                                       "A link then has no other to name");
like(dies { $orm->follow_fk(a => $row, 'nope') },                       qr/^The table 'nope' is not in the database map/,                                                                                  "An unknown table croaks");
like(dies { $orm->follow_fk(a => $row, 'b', bogus => 1) },              qr/^Unknown argument\(s\) to follow_fk\(\): bogus\. It takes: link, via at/,                                                       "Unknown arguments croak");
like(dies { $orm->follow_fk(a => $row, 'b', 'link') },                  qr/^Odd number of options to follow_fk\(\)/,                                                                                       "An option without a value croaks");
like(dies { $orm->follow_fk(a => 'x', 'b', link => {b1 => 'id'}) },     qr/^follow_fk\(\) needs row data/,                                                                                                 "Row data is required");

my $single = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, fks => {a => {b => [{b2 => 'id'}]}});
is($single->follow_fk(a => $row, 'b')->only->{id}, 2, "The only key between two tables needs no link");
like(dies { $single->follow_fk(a => $row, 'b', link => {b1 => 'id'}) }, qr/^The link \(b1 => id\) matches no foreign key between 'a' and 'b'/, "but a wrong link still croaks");

my $wide = DBIx::QuickORM->new(dbh => $dbh, fks => {a => {b => [{b1 => 'id'}, {b1 => 'id', b2 => 'code'}]}});
like(dies { $wide->follow_fk(a => $row, 'b') }, qr/Choose one with 'link': link => \{b1 => 'id'\} or link => \{b1 => 'id', b2 => 'code'\} at/, "A key of two fields is listed with both");

my $back = $orm->follow_fk(b => {id => 2}, 'a', link => {id => 'b2'});
is($back->state,                  'multi',       "A reverse link to a field that is not unique is multi");
is($back->where,                  {'a.b2' => 2}, "with the row's value in its where, the field qualified");
is([map { $_->{id} } $back->all], [1],           "and finds the rows pointing here");

my $null = $orm->follow_fk(a => {id => 1, b1 => undef}, 'b', link => {b1 => 'id'});
is($null->where, {'b.id' => object { call kind => 'sql'; call value => 'IS NULL AND 1 = 0' }}, "A NULL link value becomes a literal that is never true");
is($null->state, 'single',                                                                     "and keeps the link's state");
is([$null->all], [],                                                                           "so it matches nothing");

my $data = $orm->db_map->dump;
$data->{a}->{fk}->{ghost} = [{b1 => 'id'}];
my $ghostly = DBIx::QuickORM->new(dbh => $dbh, db_map => $data);
like(dies { $ghostly->follow_fk(a => {id => 1}, 'ghost') }, qr/^'a' has a foreign key to 'ghost', which is not in the database map/, "A key to a table outside the map croaks");

# The ORM keeps how to follow each link. A wrong link must croak after a right one too.
subtest wrong_link_after_a_right_one => sub {
    my $one   = DBIx::QuickORM->new(dbh => $dbh, row_class => undef, fks => {a => {b => [{b1 => 'id'}]}});
    my %wrong = (
        'a field name'         => ['b1',         qr/^'link' must be a hashref/],
        'an arrayref'          => [['b1'],       qr/^'link' must be a hashref/],
        'an empty hashref'     => [{},           qr/^'link' must be a hashref/],
        'fields without a key' => [{b2 => 'id'}, qr/^The link \(b2 => id\) matches no foreign key/],
    );
    for my $round (1, 2) {
        is($one->follow_fk(a => $row, 'b')->only->{id}, 1, "round $round: no link");
        is($one->follow_fk(a => $row, 'b', link => {b1 => 'id'})->only->{id}, 1, "round $round: the link of the key");
        is($one->follow_fk(a => $row, 'b', via  => {b2 => 'id'})->only->{id}, 2, "round $round: a link with via");
        like(dies { $one->follow_fk(a => $row, 'b', link => $wrong{$_}->[0]) }, $wrong{$_}->[1], "round $round: $_") for sort keys %wrong;
    }
    is([sort keys %{$one->{follow_plans}}], ["a\0b", "a\0b\0b1\0id"], "Only the two right links are kept");
};

subtest temporary_table_again => sub {
    my $one  = DBIx::QuickORM->new(dbh => $dbh, row_class => undef);
    my $data = {id => 1, x => 1, y => 2};
    for my $field ('x', 'y') {
        my $temp = $one->temp_table(name => 'again', pk => ['id'], {map { $_ => {db_type => 'integer', $_ eq $field ? (references => ['b', 'id']) : ()} } keys %$data});
        is($one->follow_fk(again => $data, 'b')->only->{id}, $data->{$field}, "The temporary table's own key on '$field' is followed") for 1, 2;
        $temp->drop;
    }
    is($one->{follow_plans} // {}, {}, "Nothing is kept for a temporary table");
};

subtest join_from => sub {
    my $chain  = DBIx::QuickORM->new(dbh => $dbh, fks => {a => {b => [{b1 => 'id'}]}, lone => {a => [{id => 'id'}]}});
    my $joined = $chain->handle('b')->join('a');
    my $via    = q[name the linked fields with via => {a field of 'b' => a field of 'lone'} at ];
    like(dies { $joined->join('lone') },                        qr/^\QThere is no foreign key between 'b' and 'lone'. Start the link at another table of the join with from => 'a', or $via/,                 "The error names the table of the join that has a foreign key");
    like(dies { $joined->join('a', as => 'a2')->join('lone') }, qr/^\QThere is no foreign key between 'b' and 'lone'. Start the link at another table of the join with from => 'a' or from => 'a2', or $via/, "or every one of them");
    is($joined->join('lone', from => 'a')->count, 1, "and join() then finds the rows");
    like(dies { $chain->handle('b')->join('lone') }, qr/^\QThere is no foreign key between 'b' and 'lone'. Name the linked fields with via => /, "With no such table, it names only via");
};

subtest caller_line => sub {
    my $file = __FILE__;
    my $line = __LINE__ + 1;
    my $join = dies { $orm->handle('a')->join('b') };
    like($join, qr/^There is more than one foreign key between 'a' and 'b'.* at \Q$file\E line $line\./, "A join's link error reports the caller's line");

    my $obj = DBIx::QuickORM->new(dbh => $dbh, fks => {a => {b => [{b1 => 'id'}, {b2 => 'id'}]}})->handle('a')->find(1);
    $line = __LINE__ + 1;
    my $follow = dies { $obj->follow_fk('lone') };
    like($follow, qr/^There is no foreign key between 'a' and 'lone'.* at \Q$file\E line $line\./, "and so does a row's follow_fk");
};

done_testing;
