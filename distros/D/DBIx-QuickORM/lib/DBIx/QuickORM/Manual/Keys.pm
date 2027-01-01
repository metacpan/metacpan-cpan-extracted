package DBIx::QuickORM::Manual::Keys;
use strict;
use warnings;

our $VERSION = '0.000042';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Keys - Primary keys: the forms they take, many keys at once, typed and generated keys, and keys for keyless tables and views.

=head1 DESCRIPTION

This page shows how to find rows by primary key, one at a time or many at once.
It also shows how to declare a key for a table or view that has no primary key
in the database, how the ORM compares typed keys, and when it generates a key.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 KEY FORMS

=for highlighter language=perl

    my $ann = $orm->insert(users => {name => 'Ann'});
    my $id  = $ann->field('id');

    my $row = $orm->find(users => $id);           # a value
    $row = $orm->find(users => [$id]);            # an arrayref, in the key's order
    $row = $orm->find(users => {id => $id});      # a hashref, other fields ignored
    $row = $orm->find(users => $ann);             # a row object, or its row data

    $orm->clear_cache(users => $id);              # clear_cache() and refresh_row() accept the same forms

=head1 MANY KEYS AT ONCE

    my $users = $orm->handle('users')->find_many([$id, $other_id]);
    my $first = $users->[0];    # the row for $id, or undef if no row has that key

    # the author of each post, without one query for each post
    my @posts   = $orm->handle('posts')->all;
    my $authors = $orm->handle('users')->find_many([map { $_->field('user_id') } @posts]);
    my $name    = $authors->[0]->field('name');    # the author of $posts[0]

C<find_many()> returns an arrayref with one entry for each key, in the order of
the keys. For more details see C<find_many()> in L<DBIx::QuickORM::Handle>.

=head1 COMPOSITE KEYS

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $tag = $orm->insert(post_tags => {post_id => $post_id, tag => 'perl'});

    $tag = $orm->find(post_tags => {post_id => $post_id, tag => 'perl'});
    $tag = $orm->find(post_tags => [$post_id, 'perl']);    # post_id, then tag, in the declared order

    my $pk = $tag->pk;    # {post_id => $post_id, tag => 'perl'}

B<NOTES:>

=over 4

=item 1.

With a composite key, the call croaks if given a single value, an arrayref of the wrong length, or a hashref missing a key field.

=back

=head1 KEYLESS TABLES AND VIEWS

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        pks         => {
            audit_log     => ['user_id', 'logged_at'],    # a table with no primary key
            popular_posts => ['id'],                     # a view
        },
    );

    my $hit = $orm->find(popular_posts => $post_id);

An ORM class declares the key with C<pk>.

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    package My::ORM;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        table audit_log     => sub { pk 'user_id', 'logged_at' };
        view  popular_posts => sub { pk 'id' };
    };

    1;

B<NOTES:>

=over 4

=item 1.

Without a key, you can insert and query rows of the table or view, but not find, update, or delete them one at a time. An insert that returns its row needs C<RETURNING> (L<DBIx::QuickORM::Manual::ReadBack/WRITES THAT NEED RETURNING>).

=item 2.

C<new()> croaks if C<pks> names a table that has a primary key.

=item 3.

The key is for the ORM only. Nothing checks that it is unique.

=back

=head1 TYPED KEYS

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    use DateTime;

    # the $orm above, whose audit_log key is user_id and logged_at
    my $entry = $orm->insert(audit_log => {
        user_id   => $id,
        logged_at => '2024-01-02 03:04:05',
        action    => 'login',
    });

    # finds the row inserted above, since the DateTime and the text are the same key
    my $logged = DateTime->new(
        year   => 2024,
        month  => 1,
        day    => 2,
        hour   => 3,
        minute => 4,
        second => 5,
    );
    my $same   = $orm->find(audit_log => [$id, $logged]);

A UUID key matches in upper case and in lower case.

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $sid     = '0190A4C2-7B3E-7C4D-8E5F-1A2B3C4D5E6F';
    my $session = $orm->insert(sessions => {id => $sid, user_id => $id});

    my $found = $orm->find(sessions => lc $sid);    # the row inserted above

If your database needs another form of the text, the C<format> hint changes what
the ORM sends for a typed field.

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        types       => {
            sessions => {
                id => {
                    class  => 'UUID',
                    format => sub { "{$_[0]}" },
                },
            },
        },
    );

    # sends '{0190a4c2-7b3e-7c4d-8e5f-1a2b3c4d5e6f}'
    my $found = $orm->find(sessions => '0190a4c2-7b3e-7c4d-8e5f-1a2b3c4d5e6f');

B<NOTES:>

=over 4

=item 1.

Every form of one key finds the same row, also in the row cache (L<DBIx::QuickORM::Manual::Caching>). For example, the upper-case and the lower-case text of a UUID are one key, and so are a DateTime and its text.

=item 2.

A timestamp with time zone matches the same instant in any zone.

=item 3.

C<format> applies to text only, not to binary fields. See L<DBIx::QuickORM::Manual::Types/"REGISTERING TYPES">.

=back

=head1 GENERATED KEYS

    my $post = $orm->insert(posts => {user_id => $id, title => 'Hello'});
    my $pid  = $post->field('id');    # filled by the database, read back

If an insert leaves out a UUID primary key, the ORM generates a new version 7
UUID for it.

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $session = $orm->insert(sessions => {user_id => $id});
    my $sid     = $session->field('id');    # '01a2334f-6fc3-7f70-...'

To turn that off, set the C<generate> hint to C<'none'>.

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        types       => {sessions => {id => {generate => 'none'}}},
    );

    $orm->insert(sessions => {user_id => $id});    # croaks, since id cannot be NULL. SQLite stores the row with a NULL id instead

C<generate> has three values:

=over 4

=item * C<prefer_db> - The default. The ORM generates the key if the database does not, or if the ORM cannot read the new key back. It cannot read a UUID back on MySQL, Oracle, and Exasol, for SQL Server tables with triggers, or through the Generic dialect without its C<returning> option.

=item * C<prefer_orm> - The ORM generates the key, even if the database would. C<new()> croaks if the column refuses values, which a C<GENERATED ALWAYS AS IDENTITY> column does.

=item * C<none> - The ORM never generates the key.

=back

B<NOTES:>

=over 4

=item 1.

If the insert has a value for the key, the ORM always uses it.

=item 2.

UUID is the only built-in type that generates keys. To write another type that generates keys, see C<generate_key_value()> in L<DBIx::QuickORM::Role::Type>.

=item 3.

On MySQL, the ORM still reads back an C<AUTO_INCREMENT> id after an insert of one row.

=item 4.

MySQL, MariaDB before 10.7, Oracle, Firebird, and Exasol have no column type for UUIDs. The ORM cannot tell that C<sessions.id> is a UUID there, so it generates no key. Set the type of the field with C<< types => {sessions => {id => 'UUID'}} >>, or in an ORM class. A field name that has C<uuid> as a word, such as C<session_uuid>, is enough if the column can hold a UUID (L<DBIx::QuickORM::Type::UUID>).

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
