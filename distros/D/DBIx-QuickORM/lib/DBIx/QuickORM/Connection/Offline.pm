package DBIx::QuickORM::Connection::Offline;
use strict;
use warnings;

our $VERSION = '0.000033';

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

What C<offline> on an ORM class (see L<DBIx::QuickORM::ORM>) connects through:
a L<DBIx::QuickORM::Connection> with a dialect and a map but no database. It
scans nothing and sets up no session. Its C<dbh> is a stand-in that dies
with a stack trace for any method, so anything that would send a query dies
there, while handles still build their SQL.

=head1 ATTRIBUTES

As L<DBIx::QuickORM::Connection>, with C<dialect> and C<db_map> required and
no C<dbh>, and:

=over 4

=item \%names = $conn->raw_tables

The tables and views the map lacks, by name: C<sql> for those the schema
gives as SQL, C<none> for those with a table class but no schema. A handle
naming one says how to have it offline. Default none.

=back

=cut

sub init {
    my $self = shift;
    croak "An offline connection needs the 'dialect'" unless $self->{+DIALECT};
    croak "An offline connection needs the 'db_map'"  unless $self->{+DB_MAP};
    croak "An offline connection takes no 'dbh'" if $self->{+DBH};
    $self->_init_settings;
    $self->{+RAW_TABLES} //= {};
    $self->{+DB_MAP} = $self->{+DB_MAP}->shallow_copy;
    $self->{+DBH}    = bless({}, 'DBIx::QuickORM::Connection::Offline::DBH');
    delete $self->{rescan};
    $self->{+PID} = $$;
}

=head1 PRIVATE METHODS

=over 4

=item $note = $conn->_gone_note($name)

As inherited, and for a table the map lacks, a note saying to define it
with a C<schema> block to use it offline.

=back

=cut

sub _gone_note {
    my $self   = shift;
    my ($name) = @_;
    my $why    = defined($name) && $self->{+RAW_TABLES}->{$name};
    return " (the schema gives it as SQL, which an offline ORM cannot map; define it with a 'schema' block to use it offline)" if $why && $why eq 'sql';
    return " (its table class has no schema; give it a 'schema' block to use it offline)" if $why;
    return $self->SUPER::_gone_note(@_);
}

package DBIx::QuickORM::Connection::Offline::DBH;

use Carp qw/confess/;

sub can     { undef }
sub DESTROY { }

our $AUTOLOAD;

sub AUTOLOAD {
    my ($method) = $AUTOLOAD =~ m/([^:]+)\z/;
    # A full trace: the query starts in the caller's code, many frames up.
    confess "An offline ORM has no database, so it cannot $method (it builds SQL, but sends none)";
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
