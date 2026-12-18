package DBIx::QuickORM::Manual::Errors;
use strict;
use warnings;

our $VERSION = '0.000039';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Errors - Catching and retrying database errors, by example.

=head1 DESCRIPTION

A database error is thrown as a L<DBIx::QuickORM::Exception::DB> object.
C<kind()> on it returns the kind of error, and C<retriable()> returns whether
trying again may help.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 CATCHING A DATABASE ERROR

=for highlighter language=perl

    use Scalar::Util qw/blessed/;

    my $ann = $orm->insert(users => {name => 'Ann', email => 'ann@example.com'});

    my $ok = eval {
        $orm->insert(users => {name => 'Ann Again', email => 'ann@example.com'});    # the address is taken
        1;
    };
    my $err = $@;
    unless ($ok) {
        die $err unless blessed($err) && $err->isa('DBIx::QuickORM::Exception::DB');
        die $err unless ($err->kind // '') eq 'unique_violation';
        # tell the user the address is taken
    }

=head1 WHAT AN ERROR CARRIES

    my $kind      = $err->kind;         # 'unique_violation'
    my $state     = $err->state;        # '23505', when the driver reports a SQLSTATE
    my $native    = $err->native;       # the driver's own code
    my $text      = $err->errstr;       # the driver's message
    my $sql       = $err->statement;    # the INSERT that failed
    my $message   = "$err";             # DBI's message
    my $retriable = $err->retriable;    # 0 here

B<NOTES:>

=over 4

=item 1.

C<kind()> returns one of these, the same on every database: C<unique_violation>, C<foreign_key_violation>, C<not_null_violation>, C<check_violation>, C<deadlock>, C<serialization_failure>, or C<lock_timeout>. It returns undef when the kind is unknown.

=item 2.

C<retriable()> returns 1 for a deadlock, serialization failure, or lock timeout, 0 for the other kinds, and undef when the kind is unknown.

=item 3.

L<DBIx::QuickORM::Manual::Dialects/ERRORS> shows how each database reports these errors.

=back

=head1 THE ORM'S OWN ERRORS

    my $croaked = !eval { $orm->insert(users => {nope => 1}); 1 };
    my $plain   = !ref($@);    # true: a plain string

B<NOTES:>

=over 4

=item 1.

The ORM's own complaints are plain strings, not exception objects.

=back

=head1 UNKNOWN ERRORS

    my $failed  = !eval { $orm->handle(\'SELECT * FROM no_such_table')->all; 1 };
    my $unknown = blessed($@) && !defined $@->kind;    # true for a missing table, a syntax error, or a lost connection

=head1 RETRYING

    my $post_id = $orm->insert(posts => {user_id => $ann->field('id'), title => 'Hello'})->field('id');

    $orm->txn(
        isolation => 'serializable',    # a conflicting write is then a serialization failure
        retry     => 3,                 # runs the whole block again, in a new transaction, up to 3 more times
        sub {
            my $post = $orm->find(posts => $post_id);
            $post->update({views => $post->field('views') + 1});
        },
    );

B<NOTES:>

=over 4

=item 1.

The block runs again only after a retriable error. Any other error is rethrown at once. If every attempt fails, the last error is rethrown.

=item 2.

The block must be safe to run again, since anything it did outside the database happens again too.

=item 3.

At the default C<read committed> level, this read-then-write does not fail. It silently overwrites the other write (L<DBIx::QuickORM::Manual::Transactions/RETRY>).

=back

=head1 AFTER AN ERROR IN A TRANSACTION

    my $txn = $orm->txn;
    my $dup = !eval { $orm->insert(users => {name => 'Dup', email => 'ann@example.com'}); 1 };
    $txn->rollback;    # after an error only a rollback works

    # a savepoint keeps the outer transaction going
    $orm->txn(sub {
        my $ok = eval {
            $orm->txn(sub { $orm->insert(users => {name => 'Dup', email => 'ann@example.com'}) });
            1;
        };
        unless ($ok) {
            my $err = $@;
            die $err unless blessed($err) && $err->isa('DBIx::QuickORM::Exception::DB');
            die $err unless ($err->kind // '') eq 'unique_violation';
        }
        $orm->insert(users => {name => 'Bob'});    # the transaction goes on
    });

B<NOTES:>

=over 4

=item 1.

If a statement fails, its transaction fails too, even when you catch the error. From then on, every statement croaks until you roll back, and calling C<commit()> rolls back and croaks.

=item 2.

If the block dies, the ORM rolls back its transaction or savepoint, then rethrows the error.

=item 3.

Catch only the error you expect. A bare C<eval> swallows every error.

=item 4.

DuckDB has no savepoints, so the nested form croaks there.

=item 5.

See L<DBIx::QuickORM::Manual::Transactions/"A FAILED STATEMENT">.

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
