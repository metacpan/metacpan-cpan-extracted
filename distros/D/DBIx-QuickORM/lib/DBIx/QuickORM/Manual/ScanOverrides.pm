package DBIx::QuickORM::Manual::ScanOverrides;
use strict;
use warnings;

our $VERSION = '0.000037';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::ScanOverrides - Change or add to what the database scan finds.

=head1 DESCRIPTION

The ORM scans the database for its tables, fields, keys, and types. The
arguments of C<new()> and the DSL keywords on this page change what the scan
found, or add what it cannot find.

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

C<override> takes any argument of C<new()> except the connection ones.

=back

=head1 TYPES

=head2 types

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        types       => {
            users => {
                # no type: the JSON text in and out
                prefs => undef,

                # no class: stays DateTime, with a format hint that drops fractional seconds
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

In an ORM class, C<type> goes in the table's sub:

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

The hashref form takes C<class>, C<format>, and C<generate>. Without C<class> the field keeps its type.

=item 3.

C<generate> says when a key left out of an insert gets a value from its type (L<DBIx::QuickORM::Manual::Keys>).

=item 4.

Either form replaces the field's hints. The ORM croaks if the hashref has any other key.

=back

=head2 type_options

C<type_options> gives hints for every field of a type:

    my $orm = DBIx::QuickORM->new(
        credentials  => \%credentials,
        type_options => {
            DateTime => {format => sub { $_[0] =~ s/\.\d+//r }},    # drops fractional seconds on every DateTime field
        },
    );

B<NOTES:>

=over 4

=item 1.

When a field has its own hints in C<types>, those take priority, one hint at a time.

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

C<append_autotype> adds to the C<autotype> list, or to the default one.

=item 2.

C<types> takes priority over both. It sets one field's type, whatever the scan picked.

=item 3.

Array fields (C<integer[]> and the like) are never autotyped. Give them a type with C<types>.

=item 4.

A type claims fields through C<base_types()> or C<matches()> (L<DBIx::QuickORM::Manual::Types>).

=item 5.

C<Boolean> also claims C<tinyint(1)> fields on MySQL and MariaDB. To leave those numbers, list C<Boolean::Strict> in its place (L<DBIx::QuickORM::Type::Boolean::Strict>).

=back

=head1 TIME ZONES

The ORM sets the session time zone on every connection. It uses C<UTC> unless
you give another zone.

    my $ny = DBIx::QuickORM->new(
        credentials => \%credentials,
        time_zone   => 'America/New_York',    # or tz => ...
    );

    my $ann = $ny->insert(users => {
        name    => 'Ann',
        created => DateTime->new(year => 2024, month => 7, day => 1, hour => 9),    # no zone: 9:00 in New York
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

The session time zone matters for timestamps with a time zone (C<users.created> is one on PostgreSQL). Their values come back in the session zone, and a DateTime with no zone is taken to be in it.

=item 2.

A DateTime with a zone keeps its instant, whatever the session zone.

=item 3.

Dates and timestamps without a zone are wall-clock values. They are written and read as they are, never converted.

=item 4.

On MySQL and MariaDB, C<TIMESTAMP> is the zoned type and C<DATETIME> is the wall-clock type. During the hour that a daylight saving zone repeats, a C<TIMESTAMP> may read back an hour off.

=item 5.

SQLite has no session time zone.

=item 6.

A named zone on MySQL and MariaDB needs the server's time zone tables. An offset such as C<+05:30> always works there. DuckDB takes names only.

=item 7.

To show local times, keep the default C<UTC> and convert for display: C<< $value->datetime->set_time_zone($zone) >>.

=item 8.

The ORM croaks if you give both C<time_zone> and C<tz>.

=back

L<DBIx::QuickORM::Manual::Dialects/"TIME ZONES"> and L<DBIx::QuickORM::Type::DateTime> have the details per database.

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

Leaving fields out can make held rows stale (L<DBIx::QuickORM::Manual::Caching/"FIELDS LEFT OUT OF A SELECT">).

=back

=head1 FOREIGN KEYS

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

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

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    orm {
        table comments => sub {
            fk users => {user_id => 'id'};
        };
    };

B<NOTES:>

=over 4

=item 1.

If a key matches one the database declares, the ORM ignores it. If a key covers the same fields but maps them differently, the ORM croaks.

=item 2.

For a one-off call, C<via> does the same without declaring anything (L<DBIx::QuickORM::Manual::ForeignKeys/"KEYS THE DATABASE DOES NOT DECLARE">).

=back

=head1 PRIMARY KEYS

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    # a view has no primary key the database can report
    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        pks         => {popular_posts => ['id']},
    );

    my $popular = $orm->find(popular_posts => $post_id);

In an ORM class:

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    orm {
        view popular_posts => sub { pk 'id' };
    };

B<NOTES:>

=over 4

=item 1.

C<pks> also gives a key to a table the database reports no primary key for.

=item 2.

The ORM trusts the key you give. If two rows share it, writes change both.

=item 3.

The ORM croaks if C<pks> names a table that already has a primary key, or a field that does not exist.

=item 4.

A write to a view's base table does not clear the view's cached rows. Call C<refresh()> on view rows that must be current.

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

Without C<elective>, the ORM croaks if an argument names a missing table.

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
