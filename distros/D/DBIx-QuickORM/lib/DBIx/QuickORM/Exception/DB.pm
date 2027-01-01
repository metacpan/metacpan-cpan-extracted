package DBIx::QuickORM::Exception::DB;
use strict;
use warnings;

our $VERSION = '0.000042';

use Object::HashBase qw{
    <kind
    <state
    <native
    <errstr
    <statement
    <message
};

use overload '""' => sub { $_[0]->{+MESSAGE} }, bool => sub { 1 }, fallback => 1;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Exception::DB - A classified database error.

=head1 DESCRIPTION

This exception is thrown when the database reports an error on the ORM's handle. Use it to tell
what went wrong and whether a retry may help.

=head1 SYNOPSIS

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=for highlighter language=perl

    use Scalar::Util qw/blessed/;

    my $ok = eval { $orm->insert(users => {name => $name, email => $email}); 1 };
    unless ($ok) {
        my $err = $@;
        die $err unless blessed($err) && $err->isa('DBIx::QuickORM::Exception::DB');
        return already_registered($email) if ($err->kind // '') eq 'unique_violation';
        die $err;
    }

B<NOTES:>

=over 4

=item 1.

The exception stringifies to DBI's message, so matching C<$@> against DBI's text still works.

=item 2.

Errors in how the ORM was called are plain strings, not exceptions of this class.

=back

For more details see L<DBIx::QuickORM::Manual::Errors>.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $kind = $err->kind

Returns the kind of error as a string, or undef if the dialect cannot tell. The
kinds have the same names on every database:

=over 4

=item * C<unique_violation> - Another row has the same value in a unique key or primary key.

=item * C<foreign_key_violation> - The row points at a row that does not exist, or other rows still point at this one.

=item * C<not_null_violation> - A C<NOT NULL> field has no value.

=item * C<check_violation> - A C<CHECK> constraint refused the row.

=item * C<deadlock> - Two transactions waited for each other's locks.

=item * C<serialization_failure> - The transaction conflicts with changes that another transaction made.

=item * C<lock_timeout> - The statement did not get a lock in time, or the SQLite database was locked.

=back

=item $sqlstate = $err->state

Returns the SQLSTATE code reported by the driver, as a string. Returns undef if the driver did not report a code.

B<NOTES:>

=over 4

=item 1.

Some drivers report a generic SQLSTATE (C<S1000>, C<HY000>) for most errors.

=back

=item $code = $err->native

Returns the driver's native error code, which DBI returns from C<err()>.

=item $text = $err->errstr

Returns the driver's error text, which DBI returns from C<errstr()>. If the driver returns it as UTF-8 bytes, it is decoded.

=item $sql = $err->statement

Returns the SQL last run on the DBI handle, as a string, or undef if DBI does not know it.

=item $text = $err->message

Returns the full error message reported by DBI, as a string.

B<NOTES:>

=over 4

=item 1.

The exception stringifies to this message. The default message is the text from C<errstr()>. If there is no error text, the default is C<Unknown database error>.

=back

=back

=cut

sub init {
    my $self = shift;
    $self->{+MESSAGE} //= $self->{+ERRSTR} // 'Unknown database error';
}

=pod

=over 4

=item $bool = $err->retriable

Returns whether running the transaction again may get past the error. It
returns 1 for a deadlock, serialization failure, or lock timeout, 0 for a
constraint violation, and undef if the kind is unknown.

    use Scalar::Util qw/blessed/;

    eval { $orm->insert(users => {email => 'nobody@example.com'}) };
    my $not_null = blessed($@) && $@->retriable;    # 0, because users.name is NOT NULL and the insert fails every time

    eval { $orm->handle(\'SELECT * FROM no_such_table')->all };
    my $missing = blessed($@) && $@->retriable;     # undef, because the dialect cannot classify it

B<NOTES:>

=over 4

=item 1.

C<< $orm->txn(retry => $n, sub { ... }) >> uses C<retriable()> to decide whether to run the block again.

=back

=back

=cut

my %RETRIABLE = (
    (map { $_ => 1 } qw/deadlock serialization_failure lock_timeout/),
    (map { $_ => 0 } qw/unique_violation foreign_key_violation not_null_violation check_violation/),
);

sub retriable {
    my $self = shift;
    my $kind = $self->{+KIND};
    return undef unless defined $kind;
    return $RETRIABLE{$kind};
}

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
