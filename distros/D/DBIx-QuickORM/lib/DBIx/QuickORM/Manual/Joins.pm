package DBIx::QuickORM::Manual::Joins;
use strict;
use warnings;

our $VERSION = '0.000042';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Joins - Joining tables with a handle, by example.

=head1 DESCRIPTION

A join reads rows of several tables in one query. It returns
L<DBIx::QuickORM::JoinRow> objects, and each one holds a row object for each
table.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 INNER AND LEFT JOINS

=for highlighter language=perl

    my $joined = $orm->handle('posts')->join('users')->order_by('posts.id');

    my @pairs = $joined->all;
    my $count = $joined->count;

    my $it = $joined->iter;
    while (my $pair = $it->next) {
        my $post   = $pair->row('posts');                 # a full posts row
        my $author = $pair->row('users')->field('name');
        my @names  = $pair->aliases;                      # ('posts', 'users')
    }

    # every user, with or without posts. row('posts') is undef for users without posts
    my @everyone = $orm->handle('users')->left_join('posts')->order_by('users.id')->all;

B<NOTES:>

=over 4

=item 1.

A join handle is a handle, so the read methods, such as C<all()>, C<iter()>, and C<count()>, work on it.

=item 2.

C<row()> returns the table's row in its row class, with every row method.

=item 3.

C<join()> and C<inner_join()> are the same.

=item 4.

The join condition comes from the foreign key between the tables. If the tables have more than one foreign key between them, give C<link> (L</SELF JOINS>). If there is no foreign key between them, give C<via> (L<DBIx::QuickORM::Manual::ForeignKeys/"UNDECLARED FOREIGN KEYS">).

=back

=head1 USERS WITH THEIR POSTS

A join row holds one user and one post, so a user with two posts is returned
twice. To collect the posts of each user, group the join rows by user:

    my (@users, %posts_of);
    for my $pair ($orm->handle('users')->left_join('posts')->order_by(['users.id', 'posts.id'])->all) {
        my $user = $pair->row('users');
        my $post = $pair->row('posts');    # undef for a user without posts
        my $id   = $user->field('id');

        push @users => $user unless $posts_of{$id};
        $posts_of{$id} //= [];
        push @{$posts_of{$id}} => $post if $post;
    }

    my $count = @{$posts_of{$users[0]->field('id')}};    # the number of posts of the first user

=head1 FILTERING, ORDERING, AND FIELDS

    my @popular = $orm->handle('posts')
        ->join('users')
        ->where({
            'users.name'  => 'Ann',
            'posts.views' => {'>' => 5},
        })
        ->order_by([{-desc => 'posts.views'}, 'posts.id'])
        ->fields(['posts.title', 'users.name'])    # each primary key is added
        ->all;

B<NOTES:>

=over 4

=item 1.

Fields are named C<alias.field>. The default alias is the table name. Use the C<as> option to set a different alias.

=back

=head1 ALIASES

    my @by_author = $orm->handle('posts')->join('users', as => 'author')->order_by('author.name')->all;

    my $writer = $by_author[0]->row('author')->field('name');

=head1 SELF JOINS

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    # each referred user with whoever referred them
    my @referred = $orm->handle('users')
        ->join(
            'users',
            as   => 'referrer',
            link => {referred_by => 'id'},
        )
        ->order_by('users.id')
        ->all;

    my $who = $referred[0]->row('users')->field('name');
    my $by  = $referred[0]->row('referrer')->field('name');

    # the other way: each referrer with the users they referred
    my @referrals = $orm->handle('users')
        ->join(
            'users',
            as   => 'referral',
            link => {id => 'referred_by'},
        )
        ->order_by('referral.id')
        ->all;

B<NOTES:>

=over 4

=item 1.

C<link> takes a hashref of the form C<< {from_field => joined_field} >>.

=item 2.

A table that references itself can be joined in either direction, so you must pass C<link> to say which.

=item 3.

A row can appear on both sides of such a join, with different fields. Then only the row of the handle's own table can be updated. The row of the joined side needs a C<refresh()> first.

=back

=head1 JOINING FROM A JOINED TABLE

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my @chain = $orm->handle('posts')
        ->join('users')
        ->left_join(
            'users',
            as   => 'referrer',
            from => 'users',
            link => {referred_by => 'id'},
        )
        ->order_by('posts.id')
        ->all;

    my $referrer = $chain[0]->row('referrer');    # undef when the author was not referred

B<NOTES:>

=over 4

=item 1.

The C<from> option takes the alias of a table already in the join. The default is the handle's own table.

=back

=head1 JOINING THROUGH A THIRD TABLE

To find the users who commented on a post, start with the table that has the
keys of both.

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    my @commenters = map { $_->row('users') } $orm->handle('comments')
        ->join('users', via => {user_id => 'id'})
        ->where({'comments.post_id' => $post_id})
        ->order_by('users.name')
        ->all;    # one user for each comment on the post

B<NOTES:>

=over 4

=item 1.

A user with two comments on the post is returned twice.

=item 2.

This join needs C<via>, because the database declares no foreign key for C<comments.user_id>.

=back

=head1 JOIN ROWS

    my @pairs = $orm->handle('users')->join('posts')->order_by('posts.id')->all;    # one per post

    my $data = $pairs[0]->data;    # {'users.id' => 1, 'users.name' => 'Ann', 'posts.title' => 'Hello', ...}

    my @raw = $orm->handle('users')->join('posts')->row_class(undef)->all;    # hashrefs keyed by table.field

    $pairs[0]->row('posts')->update({views => 11});    # write through a table's row

B<NOTES:>

=over 4

=item 1.

A user with two posts is in two join rows, and both hold the same user row object. To collect the posts of each user, see L</"USERS WITH THEIR POSTS">.

=item 2.

A join row has no write methods. Write through the row returned by C<row()>.

=item 3.

L<DBIx::QuickORM::Manual::ForeignKeys/"FOLLOWING KEYS FROM AGGREGATE AND JOIN ROWS"> shows how to follow keys from a join row.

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
