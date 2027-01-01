package DBIx::QuickORM::Manual::Errors;
use strict;
use warnings;

our $VERSION = '0.000042';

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

=head1 THE ERROR OBJECT

    my $kind      = $err->kind;         # 'unique_violation'
    my $state     = $err->state;        # '23505', when the driver reports a SQLSTATE
    my $native    = $err->native;       # the driver's own code
    my $text      = $err->errstr;       # the driver's message
    my $sql       = $err->statement;    # the INSERT that failed
    my $message   = "$err";             # DBI's message
    my $retriable = $err->retriable;    # 0 here

C<kind()> returns the same names on every database:

=over 4

=item * C<deadlock>, C<serialization_failure>, C<lock_timeout> - Another attempt may work. C<retriable()> returns 1.

=item * C<unique_violation>, C<foreign_key_violation>, C<not_null_violation>, C<check_violation> - Another attempt does not help. C<retriable()> returns 0.

=item * undef - Any other error. C<retriable()> returns undef too (L</"UNKNOWN ERRORS">).

=back

L<DBIx::QuickORM::Manual::Dialects/ERRORS> shows how each database reports
these errors.

=head1 THE ORM'S OWN ERRORS

If the ORM itself refuses a call, the error is a plain string, not an object:

    my $croaked = !eval { $orm->insert(users => {nope => 1}); 1 };
    my $plain   = !ref($@);    # true: a plain string

B<NOTES:>

=over 4

=item 1.

A handle builds its SQL when it reads or writes, so a mistake that the ORM finds in C<limit()> or C<where()> shows up there. The last line of the error names that call, such as C<(from all() at app.pl line 8)>.

=item 2.

An error of the database names no line of your code. A misspelled field in C<where()> is such an error.

=back

=head1 UNKNOWN ERRORS

C<kind()> returns undef for every error that is not in the list above:

    my $failed  = !eval { $orm->handle(\'SELECT * FROM no_such_table')->all; 1 };
    my $unknown = blessed($@) && !defined $@->kind;    # true for a missing table, a syntax error, or a lost connection

If the connection was lost, later queries croak until you call C<reconnect()>,
unless you passed C<ping_after> to C<new()>
(L<DBIx::QuickORM::Manual::Background/LOST CONNECTIONS>).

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

If a statement fails, its transaction fails too, even when you catch the error. From then on, every statement croaks until you roll back, and calling C<commit()> rolls back and croaks (L<DBIx::QuickORM::Manual::Transactions/"A FAILED STATEMENT">).

=item 2.

If the block dies, the ORM rolls back its transaction or savepoint, then rethrows the error.

=item 3.

Catch only the error you expect. A bare C<eval> swallows every error.

=item 4.

DuckDB and Exasol have no savepoints, so the nested form croaks there.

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
