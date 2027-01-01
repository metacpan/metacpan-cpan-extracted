# Test origin: AI
use Test2::V0;

use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use DBIx::QuickORM;
use DBIx::QuickORM::Process::InstallAccessors;

{

    package AccT::Mine;
    use parent 'DBIx::QuickORM::Row';
    sub qorm_single_table { 'users' }
    sub qorm_accessors    { 1 }
    sub name              { 'mine' }
}
{

    package AccT::MineG;
    use parent 'DBIx::QuickORM::Row';
    sub qorm_accessors { 1 }
}
{

    package AccT::Plain;
    use parent 'DBIx::QuickORM::Row';
}
{

    package AccT::Off;
    our @ISA = ('AccT::Mine');
    sub qorm_single_table { 'tags' }
    sub qorm_accessors    { 0 }
}

sub dbh {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do($_)
        for (
        "CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT, bio TEXT, \"update\" TEXT, \"delete\" TEXT, fields TEXT, \"2fa\" TEXT)",
        "CREATE TABLE tags (id INTEGER PRIMARY KEY, label TEXT)",
        );
    return $dbh;
}

sub orm { DBIx::QuickORM->new(dbh => dbh(), @_) }

subtest new => sub {
    like(dies { DBIx::QuickORM::Process::InstallAccessors->new(classes => {}) },            qr/'map' is required/,                      "map is required");
    like(dies { DBIx::QuickORM::Process::InstallAccessors->new(map     => orm()->db_map) }, qr/'classes' must be a hashref of classes/, "classes is required");
};

subtest opt_in => sub {
    my $orm = orm(generate_row_classes => {namespace => 'AccT::G1', accessors => 1}, row_classes => {tags => 'AccT::Plain'});
    ok(AccT::G1::Users->can('bio'),      "A generated class gets field accessors");
    ok(!AccT::Plain->can('label'),       "A class that does not ask is not touched");
    ok(!DBIx::QuickORM::Row->can('bio'), "The default row class never gets accessors");

    my $off = orm(generate_row_classes => 'AccT::G2');
    ok(!AccT::G2::Users->can('bio'), "Without accessors, generated classes get none");

    my $mine = orm(row_classes => {users => 'AccT::Mine', tags => 'AccT::Off'});
    ok(AccT::Mine->can('bio'),   "A class for one table whose qorm_accessors() returns true gets them");
    ok(!AccT::Off->can('label'), "A subclass whose qorm_accessors() returns false does not");

    my $inherit = orm(generate_row_classes => 'AccT::G3', row_class => 'AccT::MineG');
    ok(defined(&AccT::G3::Tags::label), "A generated class inherits qorm_accessors() from its parent");
    ok(!defined(&AccT::MineG::label),   "and the shared parent gets none");
};

{

    package AccT::NoTable;
    use parent 'DBIx::QuickORM::Row';
    sub qorm_accessors { 1 }
}
{

    package AccT::ListOnly;
    use parent 'DBIx::QuickORM::Row';
    sub qorm_field_accessors { 'name' }
}
{

    package AccT::ForUsers;
    use parent 'DBIx::QuickORM::Row';
    sub qorm_single_table { 'users' }
    sub qorm_accessors    { 1 }
}
{

    package AccT::ForUsersOff;
    use parent 'DBIx::QuickORM::Row';
    sub qorm_single_table { 'users' }
}

subtest single_table => sub {
    is(DBIx::QuickORM::Row->qorm_single_table, undef, "The default row class is for no one table");

    like(
        dies { orm(row_classes => {users => 'AccT::NoTable'}) },
        qr/^The row class 'AccT::NoTable' of the table 'users' asks for accessors, but its qorm_single_table\(\) returns undef\. Only a class for one table gets accessors/,
        "A class that asks for accessors and is for no one table croaks"
    );
    like(dies { orm(row_class   => 'AccT::NoTable') },             qr/^The row class 'AccT::NoTable' of the table 'tags' asks for accessors/,   "including the ORM's row_class");
    like(dies { orm(row_classes => {users => 'AccT::ListOnly'}) }, qr/^The row class 'AccT::ListOnly' of the table 'users' asks for accessors/, "An explicit list counts as asking");

    like(
        dies { orm(row_classes => {tags => 'AccT::ForUsers', users => undef}) },
        qr/^The row class 'AccT::ForUsers' is for the table 'users' \(from its qorm_single_table\(\)\), but the table 'tags' uses it\. A class with accessors may serve only the table it names/,
        "A class used for another table croaks"
    );
    like(dies { orm(row_classes => {tags => 'AccT::ForUsers', users => 'AccT::ForUsers'}) }, qr/^The row class 'AccT::ForUsers' is for the table 'users' .* but the table 'tags' uses it/, "and so does a class two tables use");
    ok(lives { orm(row_classes => {tags => 'AccT::ForUsersOff', users => 'AccT::ForUsersOff'}) }, "A class for one table that asks for nothing may serve others");
};

subtest skips => sub {
    orm(row_classes => {users => 'AccT::Mine', tags => undef});
    ok(AccT::Mine->can('update') == DBIx::QuickORM::Row->can('update') && AccT::Mine->can('delete') == DBIx::QuickORM::Row->can('delete') && AccT::Mine->can('fields') == DBIx::QuickORM::Row->can('fields'), "Fields named delete, fields, or update get no accessor");
    is(AccT::Mine->name, 'mine', "A user method of the same name is not replaced");
    ok(AccT::Mine->can('update') == DBIx::QuickORM::Row->can('update'), "A field named like a row method gets no accessor");
    ok(!AccT::Mine->can('2fa'),                                         "A field whose name is not a Perl identifier gets no accessor");

    no warnings 'once';
    *AccT::G4::Users::later = sub { 'later' };
    my $dbh = dbh();
    $dbh->do("ALTER TABLE users ADD COLUMN later TEXT");
    DBIx::QuickORM->new(dbh => $dbh, generate_row_classes => {namespace => 'AccT::G4', accessors => 1});
    is(AccT::G4::Users->later, 'later', "A method defined before the ORM is built is skipped");
};

subtest rescan => sub {
    my $dbh = dbh();
    DBIx::QuickORM->new(dbh => $dbh, generate_row_classes => {namespace => 'AccT::G5', accessors => 1});
    my $bio = AccT::G5::Users->can('bio');
    ok(!AccT::G5::Users->can('extra'), "No accessor for a field the table does not have yet");

    $dbh->do("ALTER TABLE users ADD COLUMN extra TEXT");
    DBIx::QuickORM->new(dbh => $dbh, generate_row_classes => {namespace => 'AccT::G5', accessors => 1}, rescan => 1);
    ok(AccT::G5::Users->can('extra'), "A second ORM after a rescan adds the new field's accessor");
    ref_is(AccT::G5::Users->can('bio'), $bio, "and replaces nothing");
};

subtest calls => sub {
    my $orm = orm(generate_row_classes => {namespace => 'AccT::G6', accessors => 1});
    my $row = $orm->insert(users => {name => 'Ann', bio => 'x'});

    is($row->bio,               'x',   "A read returns field()");
    is($row->bio(raw => 1),     'x',   "raw => 1 returns raw_field()");
    is($row->bio(raw => 0),     'x',   "a false raw reads the inflated value");
    is($row->bio(set => 'y'),   1,     "set returns 1 when written");
    is($row->bio,               'y',   "and the row has the new value");
    is($row->bio(set => undef), 1,     "set => undef");
    is($row->bio,               undef, "writes NULL");
    is($row->bio(cas => 'z'),   1,     "cas against NULL matches");
    is($row->bio(cas => 'w'),   1,     "cas returns 1 on a match");
    $orm->connection->dbh->do("UPDATE users SET bio = 'other'");
    is($row->bio(cas => 'v'), 0,   "and 0 on a miss");
    is($row->bio,             'w', "leaving the row as it was");

    my $line = __LINE__ + 1;
    my $err  = dies { $row->bio('x') };
    like($err,                                       qr/^bio\(\) takes options, such as set => \$value, not a lone value at \Q${\__FILE__}\E line $line\./, "A lone value croaks at the caller");
    like(dies { $row->bio(set => 1, 'x') },          qr/^Odd number of arguments to bio\(\)/,                                                               "An odd list croaks");
    like(dies { $row->bio(bogus => 1) },             qr/^Unknown argument\(s\) to bio\(\): bogus\. It takes: cas, raw, set at/,                             "An unknown key croaks");
    like(dies { $row->bio(set => 1, cas => 2) },     qr/^bio\(\) takes 'set' or 'cas', not both/,                                                           "set with cas croaks");
    like(dies { $row->bio(raw => 0, set => 1) },     qr/^bio\(\) takes 'raw' only to read/,                                                                 "raw with set croaks, tested with exists");
    like(dies { $row->bio(raw => 1, cas => undef) }, qr/^bio\(\) takes 'raw' only to read/,                                                                 "raw with cas croaks");

    my $partial = $orm->handle('users')->fields(['id', 'name'])->one;
    like(dies { $partial->bio(cas => 'x') }, qr/^bio\(\) cannot compare: 'bio' was not fetched with the row\. Read it first with bio\(\), or/, "cas croaks when the field was never loaded");
    is($partial->bio, 'other', "A read of an omitted field loads it");

    $line = __LINE__ + 1;
    $err  = dies { $orm->vivify(users => {name => 'Nobody'})->bio(set => 'x') };
    like($err, qr/\(from bio\(\) at \Q${\__FILE__}\E line $line\)/, "An error from the row's method names the accessor and the caller's line");

    my $gone = $orm->insert(users => {name => 'Gone'});
    $orm->connection->dbh->do("DELETE FROM users WHERE name = 'Gone'");
    is($gone->bio(set => 'x'), 0, "set returns 0 when update() matches no row");
};

# The odd-name table gets no generated class, which warns.
sub fk_orm {
    my @args = @_;
    my $orm;
    my $w = warnings { $orm = DBIx::QuickORM->new(@args) };
    return $orm;
}

sub fk_dbh {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do($_)
        for (
        "CREATE TABLE users (id INTEGER PRIMARY KEY, uuid TEXT UNIQUE, name TEXT, referred_by INTEGER REFERENCES users (id))",
        "CREATE TABLE posts (id INTEGER PRIMARY KEY, author_id INTEGER REFERENCES users (id), editor_id INTEGER REFERENCES users (id), owner INTEGER REFERENCES users (id), \"_id\" INTEGER REFERENCES users (id), \"_uuid\" TEXT REFERENCES users (uuid), title TEXT)",
        "CREATE TABLE twins (id INTEGER PRIMARY KEY, owner_id INTEGER REFERENCES users (id), owner_uuid TEXT REFERENCES users (uuid))",
        "CREATE TABLE pairs (a INTEGER, b INTEGER, note TEXT, PRIMARY KEY (a, b))",
        "CREATE TABLE pair_notes (id INTEGER PRIMARY KEY, a INTEGER, b INTEGER, FOREIGN KEY (a, b) REFERENCES pairs (a, b))",
        "CREATE TABLE profiles (id INTEGER PRIMARY KEY, user_id INTEGER UNIQUE REFERENCES users (id))",
        "CREATE TABLE \"odd-name\" (id INTEGER PRIMARY KEY, user_id INTEGER REFERENCES users (id))",
        );
    return $dbh;
}

sub names_of {
    my ($class, @names) = @_;
    return {map { ($_ => $class->can($_) ? 1 : 0) } @names};
}

subtest fk_names => sub {
    my $orm = fk_orm(dbh => fk_dbh(), generate_row_classes => {namespace => 'AccT::F1', accessors => 1});

    is(
        names_of('AccT::F1::Posts', qw/author editor owner_row _id_row _uuid_row/),
        {author => 1, editor => 1, owner_row => 1, _id_row => 1, _uuid_row => 1},
        "Forward names drop _id, and a field without the suffix, or named _id or _uuid, gets _row"
    );
    is(names_of('AccT::F1::Twins', qw/owner owner_id_row owner_uuid_row/), {owner => 0, owner_id_row => 0, owner_uuid_row => 0}, "When _id and _uuid twins would share a name, neither gets it");
    is(
        names_of('AccT::F1::Users', qw/referred_by_row users_via_referred_by posts_via_author posts_via_editor posts_via_owner posts_via__id twins_via_owner profiles_via_user/),
        {referred_by_row => 1, users_via_referred_by => 1, posts_via_author => 1, posts_via_editor => 1, posts_via_owner => 1, posts_via__id => 1, twins_via_owner => 0, profiles_via_user => 1},
        "Reverse names are <table>_via_<field>, self-references included, and two links to one name give neither"
    );
    ok(!grep({ AccT::F1::Users->can($_) } 'odd-name_via_user'),                  "A name that is not a Perl identifier is skipped");
    ok(!AccT::F1::PairNotes->can('a_row') && !AccT::F1::PairNotes->can('pairs'), "A compound foreign key gets no accessor");
    ok(!grep({ m/^pair_notes_via/ } keys %AccT::F1::Pairs::),                    "and no reverse accessor");
    ok(AccT::F1::PairNotes->can('a'),                                            "while its fields still get field accessors");
};

subtest fk_calls => sub {
    my $orm  = fk_orm(dbh => fk_dbh(), generate_row_classes => {namespace => 'AccT::F2', accessors => 1});
    my $ann  = $orm->insert(users => {name      => 'Ann'});
    my $bob  = $orm->insert(users => {name      => 'Bob', referred_by => $ann->field('id')});
    my $post = $orm->insert(posts => {author_id => $ann->field('id'), title => 'P'});

    is($post->author->field('name'),         'Ann', "A forward accessor returns the row");
    is($bob->referred_by_row->field('name'), 'Ann', "for a self-reference too");
    is($post->editor,                        undef, "undef when the link field is undef");

    my $h = $ann->posts_via_author;
    isa_ok($h, ['DBIx::QuickORM::Handle'], "A reverse accessor to a many-row link returns a handle");
    is([map { $_->field('title') } $h->where({title => 'P'})->all],  ['P'],   "that chains");
    is([map { $_->field('name') } $ann->users_via_referred_by->all], ['Bob'], "The self-referencing reverse link");

    my $profile = $orm->insert(profiles => {user_id => $ann->field('id')});
    is($ann->profiles_via_user->field('id'), $profile->field('id'), "A reverse link to a unique field returns the row");
    is($bob->profiles_via_user,              undef,                 "or undef when there is none");

    my $partial = $orm->handle('posts')->fields(['id'])->one;
    is($partial->author->field('name'), 'Ann', "An omitted link field is loaded first");
    ok(exists $partial->row_data->{author_id}, "into the row");

    like(dies { $post->author(1) }, qr/^author\(\) takes no arguments at \Q${\__FILE__}\E line/, "FK accessors croak when given arguments");

    my $wrong = $orm->vivify(pairs => {a => 1, b => 1}, row_class => 'AccT::F2::Posts');
    like(dies { $wrong->author }, qr/\(from author\(\) at \Q${\__FILE__}\E line/, "Calling it on a row whose table lacks the link croaks");
};

subtest outside_map => sub {
    my $dbh  = fk_dbh();
    my $full = fk_orm(dbh => $dbh)->db_map->dump;
    my $orm  = DBIx::QuickORM->new(dbh => $dbh, db_map => {profiles => $full->{profiles}}, generate_row_classes => {namespace => 'AccT::F3', accessors => 1});
    ok(AccT::F3::Profiles->can('user_id'), "Field accessors are installed");
    ok(!AccT::F3::Profiles->can('user'),   "A foreign key whose other table is not in the map gets no accessor");
};

# A DSL row class for one table.
sub row_class {
    my ($name, $table, $body) = @_;
    eval "package $name; use DBIx::QuickORM::DSL ':row'; row { parent; $body }; sub qorm_single_table { '$table' } 1" or die $@;
    return $name;
}

subtest subclass_first => sub {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do($_) for "CREATE TABLE users (id INTEGER PRIMARY KEY)", "CREATE TABLE orgs (id INTEGER PRIMARY KEY, name TEXT)",
        "CREATE TABLE posts (id INTEGER PRIMARY KEY, owner_id INTEGER REFERENCES users (id))",
        "CREATE TABLE notes (id INTEGER PRIMARY KEY, owner_id INTEGER REFERENCES orgs (id))";

    {
        no strict 'refs';
        @{'AccT::A::ISA'}                      = ('DBIx::QuickORM::Row');
        @{'AccT::A::Notes::ISA'}               = ('AccT::A');
        *{'AccT::A::qorm_accessors'}           = sub { 1 };
        *{'AccT::A::qorm_single_table'}        = sub { 'posts' };
        *{'AccT::A::Notes::qorm_single_table'} = sub { 'notes' };
    }
    my $orm  = DBIx::QuickORM->new(dbh => $dbh, row_classes => {posts => 'AccT::A', notes => 'AccT::A::Notes'});
    my $org  = $orm->insert(orgs  => {name     => 'acme'});
    my $note = $orm->insert(notes => {owner_id => $org->field('id')});
    is($note->owner->field('name'), 'acme', "A subclass gets its own accessors before its parent's can shadow them");
};

# The first call for a link to a primary key uses follow_fk(). The next ones read the row without a handle, but follow
# the same rules.
subtest fk_to_primary_key => sub {
    my $dbh = fk_dbh();
    row_class('AccT::PairNote', 'pair_notes', q[fk_accessors {pair => ['pairs', link => {a => 'a', b => 'b'}]}]);
    my @args = (generate_row_classes => {namespace => 'AccT::F4', accessors => 1}, row_classes => {pair_notes => 'AccT::PairNote'});
    my $orm  = fk_orm(dbh => $dbh, @args);

    my $handles = 0;
    my $mock    = mock 'DBIx::QuickORM' => (before => [_fk_handle => sub { $handles++ }]);

    my $ann  = $orm->insert(users => {name      => 'Ann'});
    my $post = $orm->insert(posts => {author_id => $ann->field('id')});
    $orm->insert(pairs => {a => 1, b => 2, note => 'both'});
    my ($pair, $half) = map { $orm->insert(pair_notes => $_) } {a => 1, b => 2}, {a => 1};
    for my $call ('first', 'second') {
        $handles = 0;
        ref_is($post->author->row_data, $ann->row_data, "$call call: the accessor finds the row in the row cache");
        is($post->editor,              undef,  "$call call: and returns undef for a NULL link");
        is($pair->pair->field('note'), 'both', "$call call: a link to a primary key of two fields works the same");
        is($half->pair,                undef,  "$call call: with undef when one of them is NULL");
    }
    is($handles, 0, "The second calls built no handle");

    my $query_row = $orm->handle(\'SELECT id, author_id FROM posts')->row_class('AccT::F4::Posts')->one;
    like(dies { $query_row->author }, qr/^Cannot follow a foreign key from a row with no table/, "A row with no table croaks");

    my $bare = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $bare->do($_) for "CREATE TABLE users (id INTEGER PRIMARY KEY)", "CREATE TABLE posts (id INTEGER PRIMARY KEY, author_id INTEGER)", "CREATE TABLE pair_notes (id INTEGER PRIMARY KEY, a INTEGER, b INTEGER)", "CREATE TABLE pairs (a INTEGER, b INTEGER, PRIMARY KEY (a, b))";
    my $other = fk_orm(dbh => $bare, generate_row_classes => {namespace => 'AccT::F4', accessors => 1});
    $other->insert(users => {id => 1});
    like(dies { $other->insert(posts => {author_id => 1})->author }, qr/^The link \(author_id => id\) matches no foreign key between 'posts' and 'users'/, "A class shared with a database that lacks the foreign key croaks there");

    no warnings 'once';
    local *AccT::F4::Posts::follow_fk = sub { my $self = shift; $self->DBIx::QuickORM::Row::follow_fk(@_)->and({name => 'nobody'}) };
    is($post->author->count, 0, "A class with its own follow_fk() gets it called");
};

subtest explicit => sub {
    row_class('AccT::X1', 'posts',      q[field_accessors 'title', {author_id => 'author_key'}; fk_accessors 'editor_id'; fk_accessors {author_id => 'writer'}, {boss => ['users', link => {owner => 'id'}]}]);
    row_class('AccT::X2', 'posts',      q[accessors; field_accessors {title => 'headline'}; fk_accessors {writer => ['users', link => {author_id => 'id'}]}]);
    row_class('AccT::X3', 'users',      q[accessors; fk_accessors {my_posts => ['posts', link => {id => 'author_id'}]}, {referrer => ['users', link => {referred_by => 'id'}]}]);
    row_class('AccT::X4', 'pair_notes', q[fk_accessors {pair => ['pairs', link => {a => 'a', b => 'b'}]}]);

    is([AccT::X1->qorm_fk_accessors], ['editor_id', {author_id => 'writer'}, {boss => ['users', link => {owner => 'id'}]}], "Calling a keyword again appends to its list");

    my $orm = fk_orm(dbh => fk_dbh(), row_classes => {posts => 'AccT::X1', users => 'AccT::X3', pair_notes => 'AccT::X4'});
    is(names_of('AccT::X1', qw/title author_key author_id editor writer boss id author/), {title => 1, author_key => 1, author_id => 0, editor => 1, writer => 1, boss => 1, id => 0, author => 0}, "The lists work without accessors, and nothing else is generated");

    my $ann  = $orm->insert(users => {name      => 'Ann'});
    my $bob  = $orm->insert(users => {name      => 'Bob', referred_by => $ann->field('id')});
    my $post = $orm->insert(posts => {author_id => $ann->field('id'), owner => $bob->field('id'), title => 'T'});
    is($post->author_key,                                $ann->field('id'), "{field => name} renames a field accessor");
    is($post->writer->field('name'),                     'Ann',             "{field => name} renames a foreign key accessor");
    is($post->boss->field('name'),                       'Bob',             "[\$table, link => \\%link] names a forward key");
    is($post->editor,                                    undef,             "A field name gives the key's usual name");
    is([map { $_->field('title') } $ann->my_posts->all], ['T'],             "A reverse link returns its handle");
    is($bob->referrer->field('name'),                    'Ann',             "A self-referencing link by its fields");
    ok(!AccT::X3->can('referred_by_row') && !AccT::X3->can('users_via_referred_by') && !AccT::X3->can('posts_via_author'), "An explicit entry takes its link out of the generated steps, both ways");
    ok(AccT::X3->can('posts_via_editor'),                                                                                  "while other links are generated");

    $orm->connection->dbh->do("INSERT INTO pairs (a, b, note) VALUES (1, 2, 'n')");
    my $note = $orm->insert(pair_notes => {a => 1, b => 2});
    is($note->pair->field('note'), 'n', "A compound key by its link");

    fk_orm(dbh => fk_dbh(), row_classes => {posts => 'AccT::X2'});
    is(names_of('AccT::X2', qw/headline title writer author/), {headline => 1, title => 0, writer => 1, author => 0}, "A renamed field and a listed link get no generated accessor");
};

# PostgreSQL copies a foreign key to a partitioned table for each of its partitions.
subtest partitions => sub {
    my $dbh   = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    my @names = qw/events events_a events_b/;
    $dbh->do("CREATE TABLE $_ (id INTEGER PRIMARY KEY, title TEXT)") for @names;
    $dbh->do("CREATE TABLE tags (id INTEGER PRIMARY KEY, event_id INTEGER, " . join(', ' => map { "FOREIGN KEY (event_id) REFERENCES $_ (id)" } @names) . ")");
    $dbh->do("INSERT INTO $_ (id, title) VALUES (1, 'from $_')") for @names;

    my $scan = DBIx::QuickORM->new(dbh => $dbh)->db_map;
    my $orm  = sub {
        my ($partitions, @args) = @_;
        my $map = $scan->clone;
        $map->table_ref($_)->{partition} = 1 for @$partitions;
        return DBIx::QuickORM->new(dbh => $dbh, db_map => $map, @args);
    };
    my $generate = sub { (generate_row_classes => {namespace => "AccT::$_[0]", accessors => 1}) };

    $orm->([], $generate->('P1'));
    ok(!AccT::P1::Tags->can('event'), "Links to three tables that would share a name get no accessor");

    my $tag = $orm->([qw/events_a events_b/], $generate->('P2'))->insert(tags => {event_id => 1});
    is($tag->event->title, 'from events', "Links to partitions give way to the link to the whole table");
    ok(AccT::P2::EventsA->can('tags_via_event'), "while a partition keeps its accessor back");

    $orm->(\@names, $generate->('P3'));
    ok(!AccT::P3::Tags->can('event'), "Several links to nothing but partitions get no accessor");

    row_class('AccT::P4', 'tags', q[fk_accessors {event_id => 'party'}]);
    my $named = $orm->([qw/events_a events_b/], row_classes => {tags => 'AccT::P4'})->insert(tags => {event_id => 1});
    is($named->party->field('title'), 'from events', "An entry that names the field means the link to the whole table");
};

subtest explicit_errors => sub {
    my $n   = 0;
    my $err = sub {
        my ($body, @args) = @_;
        my $class = row_class('AccT::E' . ++$n, 'posts', $body);
        return dies { fk_orm(dbh => fk_dbh(), row_classes => {posts => $class}, @args) };
    };

    like($err->(q[field_accessors 'nope']),                                                                                    qr/^The field_accessors entry 'nope' of AccT::E\d+ \(for the table 'posts'\) names the field 'nope', which the table does not have/, "A field the table does not have");
    like($err->(q[field_accessors {nope => 'update'}]),                                                                        qr/names the field 'nope', which the table does not have/,                                                                           "is checked before the skip rule");
    like($err->(q[field_accessors {title => 'bad-name'}]),                                                                     qr/names the accessor 'bad-name', which is not a Perl identifier/,                                                                   "A name that is not a Perl identifier");
    like($err->(q[field_accessors {a => 'x', b => 'y'}]),                                                                      qr/^The field_accessors entry \{a => 'x', b => 'y'\} .* must be a field name or a hashref of one pair/,                              "A hashref of two pairs");
    like($err->(q[fk_accessors 'title']),                                                                                      qr/^The fk_accessors entry 'title' .* names the field 'title', which is not a single-field foreign key/,                             "A field that is not a foreign key");
    like($err->(q[fk_accessors 'author_id'], fks => {posts => {profiles => [{author_id => 'id'}]}}),                           qr/names the field 'author_id', which has more than one foreign key. Choose one with \{name => \[\$table, link => \\%link\]\}/,      "A field with two foreign keys");
    like($err->(q[fk_accessors {x => ['users', link => {title => 'id'}]}]),                                                    qr/gives a link that matches no foreign key between 'posts' and 'users'/,                                                            "A link that matches no foreign key");
    like($err->(q[fk_accessors {x => ['nope', link => {title => 'id'}]}]),                                                     qr/names the table 'nope', which is not in the database map/,                                                                        "A table not in the map");
    like($err->(q[fk_accessors {x => ['users', via => {title => 'id'}]}]),                                                     qr/has the unknown key\(s\) via. Only 'link' is supported/,                                                                          "via is not supported");
    like($err->(q[fk_accessors {x => ['users', link => {author_id => undef}]}]),                                               qr/needs 'link', a hashref of/,                                                                                                      "A link value must be a field name");
    like($err->(q[fk_accessors {x => ['users']}]),                                                                             qr/needs 'link', a hashref of \{this table's field => the other table's field\}/,                                                    "link is required");
    like($err->(q[fk_accessors {author_id => 'bad-name'}]),                                                                    qr/names the accessor 'bad-name', which is not a Perl identifier/,                                                                   "A bad fk_accessors name");
    like($err->(q[fk_accessors {'bad-name' => ['users', link => {author_id => 'id'}]}]),                                       qr/names the accessor 'bad-name', which is not a Perl identifier/,                                                                   "in the link form too");
    like($err->(q[fk_accessors {x => {}}]),                                                                                    qr/must be an arrayref of \[\$table, link => \\%link\]/,                                                                             "Another reference");
    like($err->(q[fk_accessors {w => ['users', link => {author_id => 'id'}]}, {w => ['users', link => {editor_id => 'id'}]}]), qr/names the accessor 'w', which another entry already uses for a different foreign key/,                                            "One name for two foreign keys");

};

subtest dsl_table_class => sub {
    eval <<'    EOT' or die $@;
        package AccT::TableClass::Users;
        use DBIx::QuickORM::DSL qw/:table :row/;
        table 'users';
        row { parent; accessors };
        1;
    EOT

    my $orm = DBIx::QuickORM->new(dbh => fk_dbh(), row_classes => {users => 'AccT::TableClass::Users'});
    my $ann = $orm->insert(users => {name => 'Ann'});
    is($ann->name, 'Ann', "A DSL table class with accessors gets them through an ORM, with no qorm_single_table() of its own");
};

subtest validate_first => sub {
    row_class('AccT::V1', 'posts', q[field_accessors 'title', 'nope']);
    like(dies { fk_orm(dbh => fk_dbh(), row_classes => {posts => 'AccT::V1'}) }, qr/names the field 'nope'/, "A bad entry croaks");
    ok(!AccT::V1->can('title'), "and the good entry before it is not installed");

    row_class('AccT::V2', 'users', q[field_accessors 'name']);
    row_class('AccT::V3', 'posts', q[field_accessors 'nope']);
    like(dies { fk_orm(dbh => fk_dbh(), row_classes => {users => 'AccT::V2', posts => 'AccT::V3'}) }, qr/AccT::V3 .* names the field 'nope'/, "A bad entry in a later class croaks");
    ok(!AccT::V2->can('name'), "and the earlier class gets nothing");
};

subtest reserved => sub {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE perlish (id INTEGER PRIMARY KEY, \"DESTROY\" TEXT, \"AUTOLOAD\" TEXT, \"CLONE\" TEXT)");
    DBIx::QuickORM->new(dbh => $dbh, generate_row_classes => {namespace => 'AccT::R1', accessors => 1});
    ok(defined(&AccT::R1::Perlish::id),      "Other fields get accessors");
    ok(!defined(&{"AccT::R1::Perlish::$_"}), "A field named $_ gets none") for qw/DESTROY AUTOLOAD CLONE/;

    row_class('AccT::R2', 'posts', q[field_accessors {title => 'CLONE'}]);
    like(dies { fk_orm(dbh => fk_dbh(), row_classes => {posts => 'AccT::R2'}) }, qr/names the accessor 'CLONE', which Perl calls itself/, "An explicit entry that names one croaks");
};

subtest offline_elective => sub {
    eval <<'    EOT' or die $@;
        package AccT::OffRow;
        use DBIx::QuickORM::DSL ':row';
        row { parent; field_accessors 'id'; fk_accessors {logs => ['logs', link => {id => 'user_id'}]} };
        sub qorm_single_table { 'users' }

        package AccT::OffORM;
        use DBIx::QuickORM::DSL ':orm';
        orm {
            table users => sub {
                row_class 'AccT::OffRow';
                schema { column id => sub { db_type 'integer'; primary_key } };
            };
            table logs => sub {
                elective;
                schema_sql any => 'CREATE TABLE logs (user_id integer REFERENCES users (id))', depends => ['users'];
            };
        };
        1;
    EOT

    my $orm = AccT::OffORM->offline(dialect => 'sqlite');
    ok(AccT::OffRow->can('id'),   "An offline ORM installs accessors");
    ok(AccT::OffRow->can('logs'), "An explicit entry to an elective table the ORM lacks still gets its accessor");

    my $row  = $orm->vivify(users => {id => 1});
    my $line = __LINE__ + 1;
    like(dies { $row->logs }, qr/^Elective table 'logs' is not present on this database, so method logs\(\) cannot be used at \Q${\__FILE__}\E line $line\./, "which croaks when called");
};

subtest online_elective => sub {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    $dbh->do("CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)");
    row_class('AccT::OnRow', 'users', q[accessors; fk_accessors {audit => ['audit_log', link => {id => 'user_id'}]}]);

    my $orm;
    ok(lives { $orm = DBIx::QuickORM->new(dbh => $dbh, elective => ['audit_log'], row_classes => {users => 'AccT::OnRow'}) }, "new() lives with an explicit entry to an elective table the database lacks");
    my $ann = $orm->insert(users => {name => 'Ann'});
    is($ann->name, 'Ann', "Other accessors work");

    my $line = __LINE__ + 1;
    like(dies { $ann->audit },                                                               qr/^Elective table 'audit_log' is not present on this database, so method audit\(\) cannot be used at \Q${\__FILE__}\E line $line\./, "The entry's accessor croaks when called");
    like(dies { DBIx::QuickORM->new(dbh => $dbh, row_classes => {users => 'AccT::OnRow'}) }, qr/names the table 'audit_log', which is not in the database map/,                                                                    "A table that is not elective still croaks in new()");
};

# The accessor checks for the table when it is called, so ORMs on databases with and without the table can share a
# row class, in either order.
subtest elective_per_orm => sub {
    my $n = 0;
    for my $order ([0, 1], [1, 0]) {
        my $class = 'AccT::Elective' . ++$n;
        eval "package $class; use DBIx::QuickORM::DSL ':row'; row { parent; accessors; fk_accessors {logs => ['logs', link => {id => 'user_id'}]} }; sub qorm_single_table { 'users' } 1" or die $@;
        $INC{"AccT/Elective$n.pm"} = 1;

        my %row;
        for my $has (@$order) {
            my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1, PrintError => 0});
            $dbh->do('CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT)');
            $dbh->do('CREATE TABLE logs (lid INTEGER PRIMARY KEY, user_id INTEGER REFERENCES users (id))') if $has;
            $row{$has} = DBIx::QuickORM->new(dbh => $dbh, elective => ['logs'], row_classes => {users => $class})->insert(users => {name => 'Ann'});
        }

        my $first = $order->[0] ? 'with' : 'without';
        ok(lives { $row{1}->logs }, "The ORM $first the table connected first: logs() works where the table is present") or note $@;
        like(
            dies { $row{0}->logs },
            qr/^\QElective table 'logs' is not present on this database, so method logs() cannot be used\E at \Q${\__FILE__}\E line/,
            "and croaks where it is absent",
        );

        no warnings 'redefine';
        local *DBIx::QuickORM::connection = sub { die "no connection\n" };
        like(dies { $row{1}->logs }, qr/^no connection\n?.*from logs\(\) at \Q${\__FILE__}\E line ${\__LINE__}/s, "An error from the connection names the accessor and the caller's line");
    }
};

done_testing;
