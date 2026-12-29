package DBIx::QuickORM::Manual::Keys;
use strict;
use warnings;

our $VERSION = '0.000041';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Keys - Primary keys: the forms they take, typed keys, and keys for keyless tables and views.

=head1 DESCRIPTION

This page shows the forms a primary key argument can take in C<find()>,
C<clear_cache()>, and C<refresh_row()>. It also shows how to declare a key for
a table or view that has no primary key in the database.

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

    $orm->clear_cache(users => $id);              # every key argument takes the same forms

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

Or in an ORM class:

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

A UUID key matches in either case:

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $sid     = '0190A4C2-7B3E-7C4D-8E5F-1A2B3C4D5E6F';
    my $session = $orm->insert(sessions => {id => $sid, user_id => $id});

    my $found = $orm->find(sessions => lc $sid);    # the row inserted above

A C<format> hint changes the text sent for a typed field, for a database that
wants another form:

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

Held rows (L<DBIx::QuickORM::Manual::Caching>) are keyed by the type's canonical form, so every form of one value finds the same row.

=item 2.

A timestamp with time zone matches the same instant in any zone.

=item 3.

The ORM deflates the value as given, then formats it, and sends the result to the database.

=item 4.

C<format> applies to text only, not to binary fields. See L<DBIx::QuickORM::Manual::Types/"REGISTERING TYPES">.

=back

=head1 GENERATED KEYS

    my $post = $orm->insert(posts => {user_id => $id, title => 'Hello'});
    my $pid  = $post->field('id');    # filled by the database, read back

If an insert leaves out a UUID primary key, the ORM generates a new version 7
UUID for it:

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $session = $orm->insert(sessions => {user_id => $id});
    my $sid     = $session->field('id');    # '01a2334f-6fc3-7f70-...'

The C<generate> hint turns that off:

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        types       => {sessions => {id => {generate => 'none'}}},
    );

    $orm->insert(sessions => {user_id => $id});    # croaks, since the database gets NULL for id

B<NOTES:>

=over 4

=item 1.

C<generate> takes one of three values. C<prefer_db> is the default, and with it the ORM generates a key unless the database fills the column. With C<prefer_orm> the ORM generates the key even when the database would fill the column. With C<none> the ORM never generates it.

=item 2.

If C<prefer_orm> is set on a column that refuses values (C<GENERATED ALWAYS AS IDENTITY>), building the ORM croaks.

=item 3.

MySQL cannot return a key generated by the database, so the ORM generates a UUID there even under C<prefer_db>. An C<AUTO_INCREMENT> id is still read back after a single-row insert.

=item 4.

No other built-in type generates keys. If the insert gives a value, the ORM always uses it.

=item 5.

To write a type that generates keys, see C<generate_key_value()> in L<DBIx::QuickORM::Role::Type>.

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
