package DBIx::QuickORM::Manual::ForeignKeys;
use strict;
use warnings;

our $VERSION = '0.000042';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::ForeignKeys - Following and inserting through foreign keys, by example.

=head1 DESCRIPTION

C<follow_fk()> on a row returns a handle for the rows linked to it by a
foreign key, in either direction. C<insert_fk()> and C<insert_many_fk()>
insert new rows whose foreign key points at that row.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 FOLLOWING A KEY

=for highlighter language=perl

    my $post = $orm->find(posts => $post_id);

    my $author = $post->follow_fk('users')->only;                    # the user posts.user_id points at
    my @posts  = $author->follow_fk('posts')->order_by('id')->all;    # the posts pointing at this user

=head1 SINGLE-ROW AND MULTI-ROW HANDLES

    my $one  = $post->follow_fk('users');      # single: user_id reaches the users primary key
    my $many = $author->follow_fk('posts');    # multi: any number of posts may point here

    my $user  = $one->only;      # the row, or undef
    my @all   = $many->all;
    my $state = $many->state;    # 'multi'

B<NOTES:>

=over 4

=item 1.

A handle is single when the fields it reaches are the other table's primary key or a unique key. How many rows match at the moment makes no difference.

=item 2.

C<only()> croaks on a multi handle.

=back

=head1 NARROWING AND JOINING

    my @popular = $author->follow_fk('posts')->and({views => {'>' => 5}})->all;

    my @with_author = $post->follow_fk('users')->join('posts')->order_by('posts.id')->all;

B<NOTES:>

=over 4

=item 1.

C<and()> keeps the key condition. C<where()> replaces it.

=item 2.

After C<and()> or C<where()>, the handle is neither single nor multi. C<only()> then works on it, and croaks only if more than one row matches.

=item 3.

Joins are in L<DBIx::QuickORM::Manual::Joins>.

=back

=head1 THE link OPTION

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    # users.referred_by points at users.id, one key read both ways
    my $referrer  = $bob->follow_fk('users', link => {referred_by => 'id'})->only;               # who referred Bob
    my @referrals = $ann->follow_fk('users', link => {id => 'referred_by'})->order_by('id')->all;    # whom Ann referred

    my $nobody = $ann->follow_fk('users', link => {referred_by => 'id'})->only;    # undef: Ann was not referred

B<NOTES:>

=over 4

=item 1.

C<link> takes a hashref of the form C<< {my_field => their_field} >>.

=item 2.

If more than one foreign key connects the two tables, C<follow_fk()> croaks without C<link>. It also croaks without C<link> if the foreign key is from a table to itself, because you can follow that key in both directions.

=item 3.

If the key is NULL, the handle finds no rows, not even rows holding NULL. Reading rows from it sends no query, as long as the handle has no modifier other than C<row_class()> or C<data_only()>.

=back

=head1 UNDECLARED FOREIGN KEYS

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    # comments.user_id holds a users.id, but declares no foreign key
    my $comment = $orm->insert(comments => {
        post_id => $post_id,
        user_id => $ann_id,
        body    => 'Nice',
    });

    my $who  = $comment->follow_fk('users', via => {user_id => 'id'})->only;
    my @said = $ann->follow_fk('comments', via => {id => 'user_id'})->all;

    my @pairs = $orm->handle('comments')->join('users', via => {user_id => 'id'})->all;

    my $next = $ann->insert_fk(
        'comments',
        via => {id => 'user_id'},
        {post_id => $post_id, body => 'Thanks'},
    );

B<NOTES:>

=over 4

=item 1.

The C<via> option takes a hashref of the form C<< {my_field => their_field} >> and needs no foreign key. C<follow_fk()>, C<insert_fk()>, C<insert_many_fk()>, and the join methods accept it.

=item 2.

Both tables and every field named must exist. A call croaks if given both C<via> and C<link>.

=item 3.

To declare the key once, for every call, give C<fks> to C<new()> (L<DBIx::QuickORM::Manual::ScanOverrides/"FOREIGN KEYS">).

=back

=head1 INSERTING LINKED ROWS

    my $post  = $ann->insert_fk('posts', {title => 'Hi'});                                  # user_id is Ann's id
    my $posts = $ann->insert_many_fk('posts', {title => 'A'}, {title => 'B'});               # an arrayref of rows, see note 5
    my $count = $ann->insert_many_fk('posts', count => 1, {title => 'C'}, {title => 'D'});    # 2

    my $note = $orm->insert_fk(users => {id => $ann_id}, 'posts', {title => 'Note'});    # without a row object

B<NOTES:>

=over 4

=item 1.

The key fields come from the row, so the given fields must not set them.

=item 2.

Options and rows follow the table, in any order. The options are C<link> or C<via>, plus the options accepted by C<insert()> or C<insert_many()>.

=item 3.

C<insert_fk()> and C<insert_many_fk()> insert only rows that point at the row you call them on. To add a row that this row points at, insert the new row, then call C<update()> on this row.

=item 4.

C<insert_fk()> and C<insert_many_fk()> croak if a linked value is NULL, or if the row is not in the database.

=item 5.

C<insert_many_fk()> returns an arrayref of the new rows. For that, give every row its whole primary key, or use a database with C<RETURNING>. By default, if you leave out the keys, the call warns on a database with C<RETURNING> and croaks on the others, such as MySQL (L<DBIx::QuickORM::Manual::ReadBack/WRITES THAT NEED RETURNING>).

=item 6.

If you do not need the rows, call C<insert_many_fk()> in void context, or pass C<< count => 1 >> to get the number of rows. Both work on every database.

=back

=head1 FOLLOWING KEYS WITHOUT ROW OBJECTS

    my $data = $orm->handle('posts')->data_only->where({id => $post_id})->only;    # a hashref

    my $who    = $orm->follow_fk('posts', $data, 'users')->only;
    my $by_key = $orm->follow_fk('posts', {id => $post_id}, 'users')->only;    # user_id is fetched first

B<NOTES:>

=over 4

=item 1.

When a linked field is missing, give the primary key so the ORM can fetch it.

=back

=head1 FOLLOWING KEYS FROM AGGREGATE AND JOIN ROWS

    my $stat = $orm->handle('posts')
        ->group_by('user_id')
        ->fields({
            user_id => 'user_id',
            posts   => [count => '*'],
        })
        ->order_by('user_id')
        ->one;

    my $user = $stat->follow_fk('users')->only;    # user_id kept its key

    my $pair = $orm->handle('posts')->join('users')->order_by('posts.id')->one;
    my @more = $pair->row('users')->follow_fk('posts')->all;    # each table's row is an ordinary row

B<NOTES:>

=over 4

=item 1.

See L<DBIx::QuickORM::Manual::Aggregates/"FIELD SPECS"> for which computed fields keep a foreign key, and how to declare a key on a computed field.

=back

=cut

1;

__END__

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
