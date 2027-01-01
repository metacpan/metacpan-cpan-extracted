# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;
use DBIx::QuickORM::Test qw/on_execute/;

use DBI;
use DBIx::QuickORM;

my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
$dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT NOT NULL, email TEXT UNIQUE, tags TEXT)");
$dbh->do("INSERT INTO users (id, name, email) VALUES (1, 'Robert', 'rob\@example.com')");

my $orm = DBIx::QuickORM->new(dbh => $dbh, types => {users => {tags => '+DBIx::QuickORM::Test::Type::Box'}});

my $count = sub { scalar $dbh->selectrow_array('SELECT COUNT(*) FROM users') };

sub traced {
    my ($code) = @_;
    my @sql;
    my $guard = on_execute { push @sql => $_[0] };
    my $out   = $code->();
    return ($out, @sql);
}

subtest lookup => sub {
    my ($row, @sql) = traced(sub { $orm->find_or_insert(users => {id => 1, name => 'Someone'}) });
    is($row->field('name'),                  'Robert', "Without 'by' the row is found by its primary key and returned as it is");
    is(scalar(grep { m/^\s*INSERT/i } @sql), 0,        "and nothing is written");
    like($sql[0], qr/WHERE.*\bid\b/is, "The lookup is by the key");
    unlike($sql[0], qr/\bname`?\s*=/is, "and not by the other fields");

    ($row, @sql) = traced(sub { $orm->find_or_insert(users => {email => 'rob@example.com', name => 'Someone'}, by => ['email']) });
    is($row->field('id'),   1,        "'by' names the fields the lookup matches");
    is($row->field('name'), 'Robert', "and the other fields are not written to a row found");
    like($sql[0], qr/WHERE.*`?email`?\s*=/is, "The lookup is by the 'by' fields");
    unlike($sql[0], qr/\bname`?\s*=/is, "only");
    is($count->(), 1, "Nothing was inserted");
};

subtest deflation => sub {
    my $kit = $orm->find_or_insert(users => {name => 'Kit', tags => ['a', 'b']}, by => ['name', 'tags']);
    is($kit->raw_field('tags'), 'a,b', "Without raw the fields are deflated for the insert");
    is($count->(),              2,     "which inserts the row");

    my $same = $orm->find_or_insert(users => {name => 'Kit', tags => ['a', 'b']}, by => ['name', 'tags']);
    ref_is($same->row_data, $kit->row_data, "and the 'by' values are deflated for the lookup, which finds the row");

    my $inflated = $orm->find_or_insert(users => {name => 'Kit', tags => 'box:a,b'}, by => ['name', 'tags']);
    ref_is($inflated->row_data, $kit->row_data, "An inflated plain value is deflated too");
    is($count->(), 2, "Nothing more was inserted");
};

subtest raw => sub {
    my $kit = $orm->find_or_insert(users => {name => 'Kit', tags => 'a,b'}, by => ['name', 'tags'], raw => 1);
    is($kit->raw_field('tags'), 'a,b', "raw => 1 sends the 'by' values as given: the database form finds the row");
    is($count->(),              2,     "without an insert");

    my $other = $orm->find_or_insert(users => {name => 'Kit', tags => 'box:a,b'}, by => ['name', 'tags'], raw => 1);
    is($other->raw_field('tags'), 'box:a,b', "A value not in database form is not deflated: the lookup misses and the insert sends it as given");
    is($count->(),                3,         "so a second row went in");

    # A reference under raw => 1 reaches the database handle as it is. The mock records every bound value and
    # stops at the first reference, before the driver sees it.
    my @bound;
    my $stop = "stopped at a reference bind\n";
    my $mock = mock 'DBI::st';
    $mock->around(bind_param => sub { my ($orig, $sth, $n, $v, @rest) = @_; push @bound => $v; die $stop if ref $v; $orig->($sth, $n, $v, @rest) });
    $mock->around(
        execute => sub {
            my ($orig, $sth, @v) = @_;
            push @bound => @v;
            die $stop if grep { ref } @v;
            $orig->($sth, @v);
        }
    );

    my $tags = ['x', 'y'];
    like(dies { $orm->find_or_insert(users => {name => 'Lou', tags => $tags}, by => ['name'], raw => 1) }, qr/\Q$stop\E/, "An insert under raw => 1 binds the reference");
    ref_is((grep { ref } @bound)[0], $tags, "as given, not deflated");

    @bound = ();
    like(dies { $orm->find_or_insert(users => {name => 'Lou', tags => $tags}, by => ['name', 'tags'], raw => 1) }, qr/\Q$stop\E/, "A lookup under raw => 1 binds it too");
    ref_is((grep { ref } @bound)[0], $tags, "as given");
    ok(!grep({ defined && !ref && m/x,y/ } @bound), "No deflated form of it was bound");

    undef $mock;
    is($count->(), 3, "and nothing went in");
};

subtest statement_reuse => sub {
    my %seen;
    {
        local $dbh->{Callbacks} = {
            map {
                my $how = $_;
                ($how => sub { $seen{$how}->{$_[1]}++; return })
            } qw/prepare prepare_cached/
        };
        $orm->find_or_insert(users => {id => 1, name => 'Someone'}) for 1 .. 3;
    }
    is($seen{prepare}, undef, "Finding a stored row prepares no statement of its own");
    my @reads = grep { m/^SELECT/ } keys %{$seen{prepare_cached}};
    is([map { $seen{prepare_cached}->{$_} } @reads], [3], "Three calls send one query text, through the driver's statement cache");
    like($reads[0], qr/ LIMIT 2$/, "which reads two rows at most, enough to see that 'by' matches more than one row");
};

# An SQL builder that adds a condition to every read
package My::Tenant2 {
    use parent -norequire, 'DBIx::QuickORM::SQLBuilder::SQLAbstract';
    sub select { my ($self, $source, $dialect, %params) = @_; $self->SUPER::select($source, $dialect, %params, where => {-and => [$params{where}, {tenant => 2}]}) }
}

subtest 'an SQL builder of its own' => sub {
    $dbh->do('CREATE TABLE accounts (id INTEGER PRIMARY KEY, name TEXT, tenant INTEGER)');
    $dbh->do("INSERT INTO accounts VALUES (1, 'ann', 1)");
    my $own = DBIx::QuickORM->new(dbh => $dbh, sql_builder => 'My::Tenant2', rescan => 1);
    my $ann = sub { $own->find_or_insert(accounts => {name => 'ann', tenant => 2}, by => ['name'])->field('id') };
    is($ann->(), 2, "A row that the builder leaves out is not found, so a new one is inserted");
    is($ann->(), 2, "which the next call finds");
};

subtest error_order => sub {
    my $err = dies { my $r = $orm->find_or_insert(users => {name => 'Nobody'}, by => ['email'], read_back => 'bogus') };
    like($err, qr/^find_or_insert\(\) looks for the row by its primary key, unless 'by' names other fields, and the given fields have no 'email'\. Add the value, or name other fields with 'by' at/, "A missing by field is reported before a bad read_back mode");
};

done_testing;
