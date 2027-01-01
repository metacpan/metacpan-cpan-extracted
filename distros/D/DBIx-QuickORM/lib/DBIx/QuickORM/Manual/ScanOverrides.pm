package DBIx::QuickORM::Manual::ScanOverrides;
use strict;
use warnings;

our $VERSION = '0.000042';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::ScanOverrides - Override or add to the tables, keys, and types found by the scan.

=head1 DESCRIPTION

The ORM scans the database for its tables, fields, keys, and types. The
arguments of C<new()> and the DSL keywords on this page override the scan
results, or add details that the scan does not find.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        time_zone   => 'America/New_York',
        types       => {users => {prefs => undef}},
        omit        => {users => ['prefs']},
    );

The same in an ORM class (L<DBIx::QuickORM::Manual::OrmClasses>):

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

The other examples on this page show only the C<orm> block.

B<NOTES:>

=over 4

=item 1.

Arguments given to C<new()> take priority over the ORM class (L<DBIx::QuickORM::Manual::OrmClasses/PRECEDENCE>).

=item 2.

C<override> takes any argument of C<new()> except the connection arguments.

=back

=head1 TYPES

=head2 types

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
    my $json = $ann->field('prefs');    # '{"theme": "dark"}', a string

    my $post  = $orm->insert(posts => {user_id => $ann->field('id'), title => '  Hello  '});
    my $title = $post->field('title');  # 'Hello'

In an ORM class, call C<type> inside the table's sub:

    orm {
        table users => sub {
            type prefs   => undef;
            type created => {format => sub { $_[0] =~ s/\.\d+//r }};
        };

        table posts => sub {
            type title => '+My::Type::Trimmed';
        };
    };

B<NOTES:>

=over 4

=item 1.

Give a type as a name (C<JSON> is C<DBIx::QuickORM::Type::JSON>), as C<+Full::Class>, or as undef for no type.

=item 2.

A hashref takes the keys C<class>, C<format>, and C<generate>, and the ORM croaks if it has any other key. Without C<class>, the field keeps its type.

=item 3.

C<format> is a sub that changes the text sent to the database. It gets the text returned by C<deflate()> on the type, and returns the text to send instead. The ORM calls it for values in inserts, updates, and C<where()>. It is not called when a field is read, for a value sent as given (such as a date given as text), or for a binary field (L<DBIx::QuickORM::Manual::Types/"REGISTERING TYPES">).

=item 4.

The C<generate> key controls when the type generates a value for a key field that you leave out of an insert (L<DBIx::QuickORM::Manual::Keys>).

=item 5.

If you pass C<new()> a C<db_map>, an entry in C<types> also removes the C<format> and C<generate> that the map holds for the field.

=back

=head2 type_options

Use C<type_options> to set hints for every field of a type:

    my $orm = DBIx::QuickORM->new(
        credentials  => \%credentials,
        type_options => {
            DateTime => {format => sub { $_[0] =~ s/\.\d+//r }},    # write no fractional seconds, on every DateTime field
        },
    );

B<NOTES:>

=over 4

=item 1.

A hint set for a field in C<types> replaces the same hint from C<type_options>. The other hints from C<type_options> still apply to that field.

=item 2.

There is no DSL keyword for it. Use C<override(type_options =E<gt> {...})> instead.

=back

=head2 autotype and append_autotype

The scan tries each type in the C<autotype> list on every field. When
several types claim a field, the first one is used. The default list is
C<UUID>, C<JSON>, C<DateTime>, and C<Boolean>.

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

In an ORM class:

    orm { autotype 'JSON' };

    orm { autotype };    # nothing typed

    orm { append_autotype '+My::Type::Trimmed' };

B<NOTES:>

=over 4

=item 1.

C<append_autotype> adds to the C<autotype> list, or to the default list when C<autotype> is not set.

=item 2.

C<types> takes priority over both. It sets one field's type, whatever the scan picked.

=item 3.

Array fields (C<integer[]> and the like) are never autotyped. Give them a type with C<types>.

=item 4.

C<db_type_map()> on a type returns C<claims> and C<patterns>, which decide the fields that the type takes (L<DBIx::QuickORM::Manual::Types>).

=item 5.

C<Boolean> also claims C<tinyint(1)> fields on MySQL and MariaDB, and C<bit> fields on SQL Server. To keep those fields as numbers, list C<Boolean::Strict> in place of C<Boolean> (L<DBIx::QuickORM::Type::Boolean::Strict>).

=back

=head1 TIME ZONES

The ORM sets the session time zone when it connects. The default is C<UTC>.

    use DateTime;

    my $ny = DBIx::QuickORM->new(
        credentials => \%credentials,
        time_zone   => 'America/New_York',    # or tz => ...
    );

    my $ann = $ny->insert(users => {
        name    => 'Ann',
        created => DateTime->new(    # no zone: 9:00 in New York
            year  => 2024,
            month => 7,
            day   => 1,
            hour  => 9,
        ),
    });

    my $when   = $ann->field('created')->datetime;    # a copy
    my $offset = $when->strftime('%z');               # '-0400'
    my $utc    = $when->set_time_zone('UTC')->hour;   # 13

    # the same row, through an ORM on the default UTC session
    my $utc_orm = DBIx::QuickORM->new(credentials => \%credentials);
    my $hour    = $utc_orm->find(users => $ann->field('id'))->field('created')->datetime_ref->hour;    # 13

In an ORM class:

    orm { override(time_zone => 'America/New_York') };

B<NOTES:>

=over 4

=item 1.

The session time zone matters for timestamps with a time zone (such as C<users.created> on PostgreSQL). If you write a DateTime with no zone, it is taken to be in the session zone.

=item 2.

PostgreSQL, MySQL, and MariaDB return such a value in the session zone. Other databases may return it in another zone (L<DBIx::QuickORM::Type::DateTime/"Fields with a time zone">).

=item 3.

If you write a DateTime with a zone to such a field, it keeps its instant, whatever the session zone. In a field without a time zone, its date and time are stored as they are, and the zone is lost.

=item 4.

Dates and timestamps without a zone are wall-clock values. They are written and read as they are, never converted.

=item 5.

On MySQL and MariaDB, C<TIMESTAMP> is the zoned type and C<DATETIME> is the wall-clock type. During the hour that a daylight saving zone repeats, a C<TIMESTAMP> may read back an hour off.

=item 6.

SQLite and SQL Server have no session time zone.

=item 7.

A named zone on MySQL and MariaDB needs the server's time zone tables. An offset such as C<+05:30> always works there. DuckDB takes names only.

=item 8.

To show local times, keep the default C<UTC> and convert for display: C<< $value->datetime->set_time_zone($zone) >>.

=item 9.

The ORM croaks if you give both C<time_zone> and C<tz>.

=back

For the session time zone on each database, see
L<DBIx::QuickORM::Manual::Dialects/"TIME ZONES">.

=head1 FIELDS SELECTED BY DEFAULT

    my $orm = DBIx::QuickORM->new(
        credentials    => \%credentials,
        omit           => {users => ['prefs']},    # every users field but prefs
        default_fields => {posts => ['title']},    # title and the primary key
    );

    my $ann   = $orm->find(users => $id);    # no prefs in the SELECT
    my $prefs = $ann->field('prefs');        # fetched now, with one query

    my $lean = DBIx::QuickORM->new(
        credentials => \%credentials,
        auto_omit   => {
            types    => ['DateTime'],    # users.created, by its ORM type
            db_types => ['jsonb'],       # users.prefs, by its database type
        },
    );

In an ORM class:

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

B<NOTES:>

=over 4

=item 1.

If a field was left out, the row fetches it with one query the first time you read it. In a loop, select it up front instead.

=item 2.

The ORM croaks if one table has both C<omit> and C<default_fields>, or if you omit a primary key field.

=item 3.

C<auto_omit> skips tables named in C<omit> or C<default_fields>, and never leaves out key fields or fields of a table without a primary key.

=item 4.

C<db_types> takes type names as the scan reports them. For example, PostgreSQL says C<timestamp without time zone> and C<character varying>, not C<timestamp> or C<varchar>.

=item 5.

After a read that leaves fields out, C<update()> can croak on a row object you fetched earlier with every field, until you call C<refresh()> on it (L<DBIx::QuickORM::Manual::Caching/"FIELDS LEFT OUT OF A SELECT">).

=back

=head1 FOREIGN KEYS

The examples in this section use the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    # comments.user_id holds a users.id, but declares no foreign key
    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        fks         => {comments => {users => [{user_id => 'id'}]}},
    );

    my $comment = $orm->insert(comments => {
        post_id => $post_id,
        user_id => $ann_id,
        body    => 'Nice',
    });
    my $author  = $comment->follow_fk('users')->only;

    my @with_authors = $orm->handle('comments')->join('users')->all;

In an ORM class:

    orm {
        table comments => sub {
            fk users => {user_id => 'id'};
        };
    };

B<NOTES:>

=over 4

=item 1.

If a key matches a foreign key declared by the database, the ORM ignores it. If a key covers the same fields but maps them differently, the ORM croaks.

=item 2.

For a one-off call, the C<via> argument adds the link without declaring a key (L<DBIx::QuickORM::Manual::ForeignKeys/"UNDECLARED FOREIGN KEYS">).

=back

=head1 PRIMARY KEYS

The examples in this section use the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    # a view has no primary key the database can report
    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        pks         => {popular_posts => ['id']},
    );

    my $popular = $orm->find(popular_posts => $post_id);

In an ORM class:

    orm {
        view popular_posts => sub { pk 'id' };
    };

B<NOTES:>

=over 4

=item 1.

You can also use C<pks> to set the key of a table that has no primary key in the database.

=item 2.

The ORM trusts the key you give. If two rows share it, writes change both.

=item 3.

The ORM croaks if C<pks> is given for a table that already has a primary key, or for a field that does not exist.

=item 4.

After you write to a table that a view reads, row objects from that view still hold the old values. C<find()> on the view can return the old values too, while that row is still in the row cache (L<DBIx::QuickORM::Manual::Caching/"HOW LONG ROWS STAY IN CACHE">). Call C<refresh()> on a row object that must be current.

=back

=head1 ROW CLASSES

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        row_class   => 'My::App::Row',       # every table, unless named below
        row_classes => {
            users => 'My::App::User',
            posts => undef,                  # plain hashrefs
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

In an ORM class:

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

B<NOTES:>

=over 4

=item 1.

The ORM loads a named class unless it already has a C<new()> method.

=item 2.

With C<row_namespace>, if a table's class does not exist, the table keeps the default row class.

=item 3.

A C<row_classes> entry takes priority over C<row_namespace>.

=item 4.

If C<row_class_name> returns undef, the table keeps the default row class.

=item 5.

A table class can be its own table's row class (L<DBIx::QuickORM::Manual::OrmClasses>).

=back

L<DBIx::QuickORM::Manual::RowClasses> covers writing row classes.

=head1 TABLES THAT MAY BE MISSING

    # the simple schema has no audit_log table
    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        elective    => ['audit_log'],
        omit        => {audit_log => ['action']},    # ignored instead of croaking
    );

    my $has_log = $orm->db_map->table_ref('audit_log') ? 1 : 0;    # 0

    # croaks: audit_log is elective and absent
    my $ok = eval { $orm->handle('audit_log')->all; 1 };

In an ORM class:

    orm {
        table audit_log => sub { elective };
    };

B<NOTES:>

=over 4

=item 1.

Without C<elective>, the ORM croaks if an argument refers to a missing table.

=item 2.

A table that is present behaves like any other.

=back

=head1 SOURCE

The source code repository for DBIx-QuickORM can be found at
L<https://github.com/exodist/DBIx-QuickORM>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
