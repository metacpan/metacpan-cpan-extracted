package DBIx::QuickORM::Connection::Offline;
use strict;
use warnings;

our $VERSION = '0.000042';

use Carp qw/croak/;

use parent 'DBIx::QuickORM::Connection';
use Object::HashBase qw{
    <raw_tables
};

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Connection::Offline - The stand-in connection of an offline ORM.

=head1 DESCRIPTION

This module is internal to the DBIx-QuickORM distribution.

=head1 ATTRIBUTES AND METHODS

=over 4

=item \%names = $conn->raw_tables

Returns a hashref of the tables and views missing from the map, keyed by name.

B<NOTES:>

=over 4

=item 1.

Each value is C<sql> when the schema defines the table as SQL, and C<none> when its table class has no schema.

=back

=back

=cut

sub init {
    my $self = shift;
    croak "An offline connection needs the 'dialect'" unless $self->{+DIALECT};
    croak "An offline connection needs the 'db_map'"  unless $self->{+DB_MAP};
    croak "An offline connection takes no 'dbh'" if $self->{+DBH};
    $self->_init_settings;
    $self->{+RAW_TABLES} //= {};
    $self->{+DB_MAP}     = $self->{+DB_MAP}->shallow_copy;
    $self->{+UUID_UPPER} = $self->{+DIALECT}->uuid_case eq 'upper' ? 1 : 0;
    $self->{+DBH}        = bless({}, 'DBIx::QuickORM::Connection::Offline::DBH');
    $self->{+TXNS}       = [];
    $self->{+PID}        = $$;
}

sub _gone_note {
    my $self   = shift;
    my ($name) = @_;
    my $why    = defined($name) && $self->{+RAW_TABLES}->{$name};
    return " (the schema gives it as SQL, which an offline ORM cannot map. Define it with a 'schema' block to use it offline)" if $why && $why eq 'sql';
    return " (its table class has no schema. Give it a 'schema' block to use it offline)" if $why;
    return $self->SUPER::_gone_note(@_);
}

package DBIx::QuickORM::Connection::Offline::DBH;

use Carp qw/confess/;

sub DESTROY { }

our $AUTOLOAD;

sub AUTOLOAD {
    my ($method) = $AUTOLOAD =~ m/([^:]+)\z/;
    # A full trace: the query starts in the caller's code, many frames up.
    confess "An offline ORM has no database. It builds SQL, but it cannot send any ($method() was called on its handle)";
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
