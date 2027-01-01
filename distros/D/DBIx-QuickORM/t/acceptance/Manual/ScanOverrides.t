# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/ScanOverrides.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DateTime;
use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

# Classes the examples name.
package My::Type::Trimmed {
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub type_info                       { {patterns => [qr/^title\z/]} }
    sub inflate                         { $_[1] }
    sub deflate                         { $_[1] =~ s/^\s+|\s+\z//gr }
    sub is_inflated                     { 1 }
    sub inflated_is_immutable_for_cache { 1 }
}

package My::App::Row { our @ISA = ('DBIx::QuickORM::Row') }

package My::App::User { our @ISA = ('DBIx::QuickORM::Row') }

package My::App::Row::Users { our @ISA = ('DBIx::QuickORM::Row') }

package My::App::Row::User { our @ISA = ('DBIx::QuickORM::Row') }

package main;

# The page shows only the orm block of most examples, several to a block: each runs in a class of its own here.
my $N = 0;

sub orm_classes {
    my ($text) = @_;
    my @packages;
    for my $block (grep { m/\S/ } split m/(?=^\s*orm \{)/m, $text) {
        my $package = 'My::ScanORM' . ++$N;
        eval "package $package; use DBIx::QuickORM::DSL ':orm'; $block; 1" or die $@;
        push @packages => $package;
    }
    return @packages;
}

# SYNOPSIS, the ORM class
{

    package My::App;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        override(time_zone => 'America/New_York');

        table users => sub {
            type prefs => undef;
            omit 'prefs';
        };
    };

    1;
}

do_for_pg {
    my ($db) = @_;
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);
    $db->connect->do($SCHEMA);

    # SYNOPSIS
    {
        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            time_zone   => 'America/New_York',
            types       => {users => {prefs => undef}},
            omit        => {users => ['prefs']},
        );

        my $app = My::App->new(credentials => \%credentials);
        for my $o ($orm, $app) {
            is($o->time_zone,                                   'America/New_York', "the time zone is set");
            is($o->db_map->field(users => 'prefs')->{orm_type}, undef,              "prefs has no type");
            ok(!grep({ $_ eq 'prefs' } @{$o->db_map->table_ref('users')->{default_fields}}), "prefs is omitted");
        }
    }

    # TYPES: types
    {
        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            types       => {
                users => {
                    # no type: the JSON text in and out
                    prefs => undef,

                    # no class: stays DateTime. A DateTime is written without its fractional seconds
                    created => {
                        format => sub {
                            my ($text) = @_;
                            return $text =~ s/\.\d+//r;
                        },
                    },
                },

                # a type the scan would not pick, see DBIx::QuickORM::Manual::Types
                posts => {title => '+My::Type::Trimmed'},
            },
        );

        my $ann  = $orm->insert(users => {name => 'Ann', prefs => '{"theme": "dark"}'});
        my $json = $ann->field('prefs');                                                   # '{"theme": "dark"}', a string

        my $post  = $orm->insert(posts => {user_id => $ann->field('id'), title => '  Hello  '});
        my $title = $post->field('title');                                                         # 'Hello'

        is($json,                                               '{"theme": "dark"}',              "an untyped field is the JSON text");
        is($title,                                              'Hello',                          "the type given is used");
        is($orm->db_map->field(users => 'created')->{orm_type}, 'DBIx::QuickORM::Type::DateTime', "a hint alone keeps the type");

        my ($class) = orm_classes(<<'        EOT');
    orm {
        table users => sub {
            type prefs   => undef;
            type created => {format => sub { $_[0] =~ s/\.\d+//r }};
        };

        table posts => sub {
            type title => '+My::Type::Trimmed';
        };
    };
        EOT
        my $dsl = $class->new(credentials => \%credentials);
        is($dsl->db_map->field(users => 'prefs')->{orm_type}, undef,               "type undef in the DSL");
        is($dsl->db_map->field(posts => 'title')->{orm_type}, 'My::Type::Trimmed', "a type in the DSL");
    }

    # TYPES: type_options
    {
        my $orm = DBIx::QuickORM->new(
            credentials  => \%credentials,
            type_options => {
                DateTime => {format => sub { $_[0] =~ s/\.\d+//r }},    # write no fractional seconds, on every DateTime field
            },
        );

        my $row = $orm->insert(users => {name => 'Frac', created => DateTime->new(year => 2024, month => 1, day => 2, nanosecond => 500_000_000)});
        is($row->field('created')->datetime_ref->nanosecond, 0, "the format hint drops the fraction");
    }

    # TYPES: autotype and append_autotype
    {
        # JSON only: created comes back as text, not a DateTime
        my $json_only = DBIx::QuickORM->new(
            credentials => \%credentials,
            autotype    => ['JSON'],
        );

        # nothing typed: prefs comes back as JSON text
        my $untyped = DBIx::QuickORM->new(
            credentials => \%credentials,
            autotype    => undef,
        );

        # the default list, then a type of your own
        my $more = DBIx::QuickORM->new(
            credentials     => \%credentials,
            append_autotype => ['+My::Type::Trimmed'],
        );

        is($json_only->db_map->field(users => 'created')->{orm_type}, undef,                        "autotype JSON leaves created untyped");
        is($json_only->db_map->field(users => 'prefs')->{orm_type},   'DBIx::QuickORM::Type::JSON', "and types prefs");
        is($untyped->db_map->field(users => 'prefs')->{orm_type},     undef,                        "autotype undef types nothing");
        is($more->db_map->field(posts => 'title')->{orm_type},        'My::Type::Trimmed',          "append_autotype adds a type");

        my ($x, $y, $z) = map { $_->new(credentials => \%credentials) } orm_classes(<<'        EOT');
    orm { autotype 'JSON' };

    orm { autotype };    # nothing typed

    orm { append_autotype '+My::Type::Trimmed' };
        EOT

        is($x->db_map->field(users => 'created')->{orm_type}, undef,               "autotype keyword");
        is($y->db_map->field(users => 'prefs')->{orm_type},   undef,               "an empty autotype");
        is($z->db_map->field(posts => 'title')->{orm_type},   'My::Type::Trimmed', "append_autotype keyword");
    }

    # TIME ZONES
    {
        use DateTime;

        my $ny = DBIx::QuickORM->new(
            credentials => \%credentials,
            time_zone   => 'America/New_York',    # or tz => ...
        );

        my $ann = $ny->insert(
            users => {
                name    => 'Ann',
                created => DateTime->new(         # no zone: 9:00 in New York
                    year  => 2024,
                    month => 7,
                    day   => 1,
                    hour  => 9,
                ),
            }
        );

        my $when   = $ann->field('created')->datetime;     # a copy
        my $offset = $when->strftime('%z');                # '-0400'
        my $utc    = $when->set_time_zone('UTC')->hour;    # 13

        # the same row, through an ORM on the default UTC session
        my $utc_orm = DBIx::QuickORM->new(credentials => \%credentials);
        my $hour    = $utc_orm->find(users => $ann->field('id'))->field('created')->datetime_ref->hour;    # 13

        is($offset, '-0400', "values come back in the session zone");
        is($utc,    13,      "a floating DateTime was taken to be in New York");
        is($hour,   13,      "a UTC session reads the same instant");

        my ($class) = orm_classes(q{orm { override(time_zone => 'America/New_York') };});
        is($class->new(credentials => \%credentials)->time_zone, 'America/New_York', "override sets the time zone");
    }

    # FIELDS SELECTED BY DEFAULT
    {
        my $id = $db->connect->selectrow_array("INSERT INTO users (name, prefs) VALUES ('Omit', '{\"a\": 1}') RETURNING id");

        my $orm = DBIx::QuickORM->new(
            credentials    => \%credentials,
            omit           => {users => ['prefs']},    # every users field but prefs
            default_fields => {posts => ['title']},    # title and the primary key
        );

        my $ann   = $orm->find(users => $id);          # no prefs in the SELECT
        my $prefs = $ann->field('prefs');              # fetched now, with one query

        my $lean = DBIx::QuickORM->new(
            credentials => \%credentials,
            auto_omit   => {
                types    => ['DateTime'],    # users.created, by its ORM type
                db_types => ['jsonb'],       # users.prefs, by its database type
            },
        );

        is($prefs,                                              {a => 1},                 "an omitted field is fetched when read");
        is($orm->db_map->table_ref('posts')->{default_fields},  [qw/id title/],           "default_fields adds the primary key");
        is($lean->db_map->table_ref('users')->{default_fields}, [qw/email id name uuid/], "auto_omit leaves out by type and db_type");

        my ($one, $two) = map { $_->new(credentials => \%credentials) } orm_classes(<<'        EOT');
    orm {
        auto_omit
            types    => ['DateTime'],
            db_types => ['jsonb'];

        table users => sub { omit 'prefs' };
        table posts => sub { default_fields 'title' };
    };

    orm {
        auto_omit types => ['JSON'];
        table users => sub { omit };    # a bare omit: every users field, prefs too
    };
        EOT

        is($one->db_map->table_ref('users')->{default_fields}, [qw/created email id name uuid/],       "omit beats auto_omit for its table");
        is($one->db_map->table_ref('posts')->{default_fields}, [qw/id title/],                         "default_fields keyword");
        is($two->db_map->table_ref('users')->{default_fields}, [qw/created email id name prefs uuid/], "a bare omit selects every field");
    }

    # TABLES THAT MAY BE MISSING
    {
        # the simple schema has no audit_log table
        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            elective    => ['audit_log'],
            omit        => {audit_log => ['action']},    # ignored instead of croaking
        );

        my $has_log = $orm->db_map->table_ref('audit_log') ? 1 : 0;    # 0

        # croaks: audit_log is elective and absent
        my $ok = eval { $orm->handle('audit_log')->all; 1 };

        is($has_log, 0, "the elective table is absent");
        ok(!$ok, "a handle on it croaks");
        like($@, qr/elective/, "saying it is elective");

        my ($class) = orm_classes(<<'        EOT');
    orm {
        table audit_log => sub { elective };
    };
        EOT
        ok(lives { $class->new(credentials => \%credentials) }, "elective keyword");
    }

    # ROW CLASSES
    {
        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            row_class   => 'My::App::Row',    # every table, unless named below
            row_classes => {
                users => 'My::App::User',
                posts => undef,               # plain hashrefs
            },
        );

        # a class per table, named from the table: users gets My::App::Row::Users
        my $by_name = DBIx::QuickORM->new(
            credentials   => \%credentials,
            row_namespace => 'My::App::Row',
        );

        # or name it yourself: users gets My::App::Row::User
        my $singular = DBIx::QuickORM->new(
            credentials    => \%credentials,
            row_namespace  => 'My::App::Row',
            row_class_name => sub {
                my ($table) = @_;
                return ucfirst($table =~ s/s\z//r);
            },
        );

        my $user = $orm->insert(users => {name => 'Rowan'});
        isa_ok($user, ['My::App::User'], "row_classes names users' class");
        is(ref($orm->insert(posts => {user_id => $user->field('id'), title => 'Hi'})), 'HASH', "undef gives hashrefs");
        isa_ok($by_name->find(users => $user->field('id')),  ['My::App::Row::Users'], "row_namespace");
        isa_ok($singular->find(users => $user->field('id')), ['My::App::Row::User'],  "row_class_name");

        my ($one, $two) = map { $_->new(credentials => \%credentials) } orm_classes(<<'        EOT');
    orm {
        row_class 'My::App::Row';

        table users => sub { row_class 'My::App::User' };
        table posts => sub { row_class undef };
    };

    orm {
        override(
            row_namespace  => 'My::App::Row',
            row_class_name => sub { ucfirst($_[0] =~ s/s\z//r) },
        );
    };
        EOT

        isa_ok($one->find(users => $user->field('id')), ['My::App::User'],      "row_class in a table sub");
        isa_ok($two->find(users => $user->field('id')), ['My::App::Row::User'], "row_namespace through override");
        is(ref($one->handle('posts')->first), 'HASH', "row_class undef in a table sub");
    }
};

do_for_pg {
    my ($db) = @_;
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);
    $db->connect->do($EXTENDED_SCHEMA);

    my $setup   = DBIx::QuickORM->new(credentials => \%credentials);
    my $ann_id  = $setup->insert(users => {name    => 'Ann'})->field('id');
    my $post_id = $setup->insert(posts => {user_id => $ann_id, title => 'Hit', views => 500})->field('id');

    # FOREIGN KEYS
    {
        # comments.user_id holds a users.id, but declares no foreign key
        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            fks         => {comments => {users => [{user_id => 'id'}]}},
        );

        my $comment = $orm->insert(
            comments => {
                post_id => $post_id,
                user_id => $ann_id,
                body    => 'Nice',
            }
        );
        my $author = $comment->follow_fk('users')->only;

        my @with_authors = $orm->handle('comments')->join('users')->all;

        is($author->field('name'),                      'Ann',   "follow_fk over the declared key");
        is($with_authors[0]->row('users')->field('id'), $ann_id, "and a join");

        my ($class) = orm_classes(<<'        EOT');
    orm {
        table comments => sub {
            fk users => {user_id => 'id'};
        };
    };
        EOT
        my $dsl = $class->new(credentials => \%credentials);
        is($dsl->find(comments => $comment->field('id'))->follow_fk('users')->only->field('name'), 'Ann', "fk keyword");
    }

    # PRIMARY KEYS
    {
        # a view has no primary key the database can report
        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            pks         => {popular_posts => ['id']},
        );

        my $popular = $orm->find(popular_posts => $post_id);

        is($popular->field('title'), 'Hit', "find works on the keyed view");

        my ($class) = orm_classes(<<'        EOT');
    orm {
        view popular_posts => sub { pk 'id' };
    };
        EOT
        is($class->new(credentials => \%credentials)->find(popular_posts => $post_id)->field('views'), 500, "pk keyword");
    }
};

done_testing;
