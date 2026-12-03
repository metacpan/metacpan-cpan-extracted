# Test origin: AI
use Test2::V0;
use lib 't/lib';

use File::Path qw/make_path/;
use File::Temp qw/tempdir/;

# ORM and table classes for the DSL, written where the ORM classes find them.
my $LIB;

BEGIN {
    $LIB = tempdir(CLEANUP => 1);
    my %modules = (
        'My/AutoORM.pm'            => "package My::AutoORM;\nuse DBIx::QuickORM::DSL ':orm';\norm { tables 'My::AutoTables'; auto_omit types => ['JSON'] };\n1;\n",
        'My/AutoTables/Docs.pm'    => "package My::AutoTables::Docs;\nuse DBIx::QuickORM::DSL ':table';\ntable docs => sub { type body => 'JSON' };\n1;\n",
        'My/AutoAllORM.pm'         => "package My::AutoAllORM;\nuse DBIx::QuickORM::DSL ':orm';\norm { tables 'My::AutoAllTables'; auto_omit types => ['JSON'] };\n1;\n",
        'My/AutoAllTables/Docs.pm' => "package My::AutoAllTables::Docs;\nuse DBIx::QuickORM::DSL ':table';\ntable docs => sub { type body => 'JSON'; omit; };\n1;\n",
    );
    for my $file (sort keys %modules) {
        make_path("$LIB/" . ($file =~ s{/[^/]+$}{}r));
        open(my $fh, '>', "$LIB/$file") or die "Could not write $file: $!";
        print $fh $modules{$file};
        close($fh);
    }
}

use lib $LIB;

use DBIx::QuickORM;
use DBIx::QuickORM::Test;

# A text type under JSON, so the key rules can be checked on columns every backend can index.
{

    package My::Test::AutoText;
    use parent 'DBIx::QuickORM::Type::JSON';
    sub inflate { $_[1] }
    sub deflate { $_[1] }
}

do_for_all_dbs {
    my ($db, $set) = @_;

    my $dbh = $db->connect;
    $dbh->do("CREATE TABLE owners (id INTEGER NOT NULL PRIMARY KEY, code VARCHAR(20))");
    $dbh->do("CREATE TABLE docs (id INTEGER NOT NULL PRIMARY KEY, title VARCHAR(20), body JSON)");
    $dbh->do("CREATE TABLE tagged (id INTEGER NOT NULL PRIMARY KEY, tag VARCHAR(20), uniq VARCHAR(20), owner_id INTEGER, note VARCHAR(20), UNIQUE (uniq), FOREIGN KEY (owner_id) REFERENCES owners(id))");
    $dbh->do("CREATE TABLE keyless (title VARCHAR(20), body JSON)");
    $dbh->do("INSERT INTO owners (id, code) VALUES (1, 'o')");
    $dbh->do(q{INSERT INTO docs (id, title, body) VALUES (1, 'one', '{"n":1}')});
    $dbh->do("INSERT INTO tagged (id, tag, uniq, owner_id, note) VALUES (1, 't', 'u', 1, 'n')");

    # MariaDB declares JSON as text, so the type is named for every backend.
    my %types = (docs => {body => 'JSON'}, keyless => {body => 'JSON'}, tagged => {map { $_ => '+My::Test::AutoText' } qw/tag uniq owner_id/});
    my $orm   = DBIx::QuickORM->new(dbh => $dbh, types => \%types, auto_omit => {types => ['JSON']});
    my $map   = $orm->db_map;

    subtest off_by_default => sub {
        my $plain = DBIx::QuickORM->new(dbh => $dbh, types => \%types);
        is($plain->db_map->table_ref('docs')->{default_fields}, undef, "Without auto_omit every field is selected");
    };

    subtest by_orm_type => sub {
        is($map->table_ref('docs')->{default_fields}, [qw/id title/], "A field of a named ORM type is left out of the default fields");

        my $doc = $orm->find(docs => 1);
        ok(!exists $doc->row_data->{body}, "so a find does not fetch it");
        is($doc->field('body'), {n => 1}, "reading it fetches it");
        ok(exists $doc->row_data->{body}, "and keeps it in the row data");

        my ($asked) = $orm->handle('docs')->fields([qw/id body/])->data_only->all;
        like($asked->{body}, qr/^\{"n": ?1\}\z/, "a handle's fields asks for it up front");

        is($map->table_ref('tagged')->{default_fields}, [qw/id note owner_id uniq/], "A subclass of a named type matches too");
    };

    subtest omitted_field_queries => sub {
        # Two rows, ordinary (cached) handles, on an ORM of its own so nothing is cached yet.
        $dbh->do(q{INSERT INTO docs (id, title, body) VALUES (2, 'two', '{"n":2}')});
        my $lean = DBIx::QuickORM->new(dbh => $dbh, types => \%types, auto_omit => {types => ['JSON']});

        my $selects = 0;
        my $guard   = DBIx::QuickORM::Test::on_execute(sub { $selects++ if $_[0] =~ m/^\s*SELECT/i });
        my @asked   = map { $_->field('body') } $lean->handle('docs')->fields([qw/id body/])->order_by('id')->all;
        is($selects, 1, "Naming the omitted field in fields reads both rows in one query");

        $selects = 0;
        my @lazy = map { $_->field('body') } $lean->handle('docs')->order_by('id')->all;
        undef $guard;
        is($selects,                 3,                        "Without it, one query for the rows and one per row for the field left out");
        is([map { $_->{n} } @asked], [1, 2],                   "Both read the rows' values");
        is([map { $_->{n} } @lazy],  [map { $_->{n} } @asked], "the same either way");

        $dbh->do('DELETE FROM docs WHERE id = 2');
    };

    subtest by_db_type => sub {
        my $body = $orm->db_map->field(docs => 'body');
        my $by   = DBIx::QuickORM->new(dbh => $dbh, auto_omit => {db_types => [$body->{type}]});
        is($by->db_map->table_ref('docs')->{default_fields}, [qw/id title/], "A field of a named database type is left out");

        my $title = $by->db_map->field(docs => 'title');
        my $upper = DBIx::QuickORM->new(dbh => $dbh, auto_omit => {db_types => [uc $title->{db_type}]});
        is($upper->db_map->table_ref('docs')->{default_fields}, [qw/body id/], "matched by base type, in any case, sizes ignored");
    };

    subtest keys => sub {
        my $only = DBIx::QuickORM->new(dbh => $dbh, types => \%types, auto_omit => {types => ['+My::Test::AutoText']});
        is($only->db_map->table_ref('tagged')->{default_fields}, [qw/id note owner_id uniq/], "A unique or foreign key field stays");
        is($only->db_map->table_ref('docs')->{default_fields},   undef,                       "and other types are not matched");
    };

    subtest keyless => sub {
        is($map->table_ref('keyless')->{default_fields}, undef, "A table without a primary key keeps every field, since a left out one could not be fetched later");
    };

    subtest overrides => sub {
        my $all = DBIx::QuickORM->new(dbh => $dbh, types => \%types, auto_omit => {types => ['JSON']}, omit => {docs => []});
        is($all->db_map->table_ref('docs')->{default_fields}, [qw/body id title/], "omit => {table => []} selects every field again");

        my $listed = DBIx::QuickORM->new(dbh => $dbh, types => \%types, auto_omit => {types => ['JSON']}, default_fields => {docs => [qw/body/]});
        is($listed->db_map->table_ref('docs')->{default_fields}, [qw/body id/], "default_fields chooses the fields itself");

        my $reused = DBIx::QuickORM->new(dbh => $dbh, db_map => $map);
        is($reused->db_map->table_ref('docs')->{default_fields}, [qw/id title/], "A given db_map keeps the default fields auto_omit set");
    };

    subtest dsl => sub {
        require My::AutoORM;
        is(My::AutoORM->new(dbh => $dbh)->db_map->table_ref('docs')->{default_fields}, [qw/id title/], "The orm block's auto_omit leaves the field out");

        require My::AutoAllORM;
        is(My::AutoAllORM->new(dbh => $dbh)->db_map->table_ref('docs')->{default_fields}, [qw/body id title/], "and a table class's bare omit selects every field again");
    };

    subtest bad_args => sub {
        like(dies { DBIx::QuickORM->new(dbh => $dbh, auto_omit => ['JSON']) }, qr/^'auto_omit' must be undef, or a hashref of types/, "A list croaks");
        like(dies { DBIx::QuickORM->new(dbh => $dbh, auto_omit => {kinds => ['JSON']}) },   qr/^'auto_omit' must be undef, or a hashref of types/, "and so does an unknown key");
        like(dies { DBIx::QuickORM->new(dbh => $dbh, auto_omit => {types => ['NoSuch']}) }, qr/'auto_omit' names the type 'NoSuch'/,               "A type that cannot be loaded croaks");
    };

    subtest stale_copy => sub {
        my $one = $orm->find(docs => 1);
        $one->field('body');
        my $two = $orm->handle('docs')->where({id => 1})->only;
        ok(!$one->is_canon, "A second read of the row, without a field the first holds, leaves the first not canonical");
        ok($two->is_canon,  "the second is");
        like(dies { $one->update({title => 'uno'}) }, qr/^The row data for 'docs' is no longer canonical: the row was fetched or written again elsewhere in the code, leaving this copy stale\. Construct the ORM with debug => 1 to record which call did it\./, "so the first cannot write");

        $one->refresh;
        ok($one->is_canon, "until it is refreshed");
        is($one->field('body'), {n => 1}, "keeping the field it read");
        $one->update({title => 'uno'});
        is($dbh->selectrow_array('SELECT title FROM docs WHERE id = 1'), 'uno', "and then it writes");
        $one->update({title => 'one'});
    };

    subtest writes => sub {
        my $dialect = $orm->connection->dialect;
        my $ins     = $dialect->supports_returning_insert;
        my $upd     = $dialect->supports_returning_update;

        my $new = $orm->insert(docs => {id => 2, title => 'two', body => {n => 2}});
        is(exists $new->row_data->{body}, $ins ? 1 : !!0, "An insert returns the field it wrote, where the database has RETURNING");
        is($new->field('body'),           {n => 2},       "as the database stored it");

        $new->update({body => {n => 3}});
        is(exists $new->row_data->{body}, $upd ? 1 : !!0, "So does an update");
        is($new->field('body'),           {n => 3},       "with the new value");

        # Changed behind the ORM's back, so only a value read back from the database passes.
        $dbh->do(q{UPDATE docs SET body = '{"n":4}' WHERE id = 2});
        $new->update({title => 'deux'});
        is(exists $new->row_data->{body}, $upd ? 1 : !!0, "An update keeps the field the row held, where the database has RETURNING");
        is($new->field('body'),           {n => 4},       "as the database holds it");

        $dbh->do(q{UPDATE docs SET body = '{"n":5}' WHERE id = 2});
        $new->refresh;
        ok(exists $new->row_data->{body}, "A refresh keeps the field the row held");
        is($new->field('body'), {n => 5}, "as the database holds it");

        my $plain = $orm->insert(docs => {id => 3, title => 'three'});
        ok(!exists $plain->row_data->{body}, "An insert that does not write the field leaves it out");

        $plain->update({title => 'trois'});
        ok(!exists $plain->row_data->{body}, "An update that does not write it, of a row that never read it, leaves it out");

        my $many = $orm->insert_many(docs => [{id => 4, title => 'four', body => {n => 4}}, {id => 5, title => 'five', body => {n => 5}}]);
        is([map { exists $_->row_data->{body} ? 1 : 0 } @$many],                                 $ins ? [1, 1] : [0, 0], "insert_many returns the fields its rows wrote");
        is([map { $_->field('body')->{n} } sort { $a->field('id') <=> $b->field('id') } @$many], [4, 5],                 "with their values");

        $orm->handle('docs')->where({id => {'>' => 1}})->delete;
    };

    subtest cas => sub {
        my $doc = $orm->handle('docs')->no_cache->where({id => 1})->only;
        like(
            dies { $doc->cas_update({body => {n => 9}}) },
            qr/^The 'cas' field 'body' is not in the row data\. Read it first \(\$row->field\('body'\)\), or select it with fields\(\)/,
            "A cas_update on a field the row has not read says to read it first",
        );
    };
};

done_testing;
