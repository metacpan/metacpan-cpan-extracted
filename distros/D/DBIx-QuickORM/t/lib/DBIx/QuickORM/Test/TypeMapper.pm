package DBIx::QuickORM::Test::TypeMapper;
use strict;
use warnings;

use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Process::TypeMapper;

use Exporter qw/import/;
our @EXPORT = qw/takes column_for/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Test::TypeMapper - Shortcuts for tests of column types.

=head1 DESCRIPTION

A dialect may be given as an object, or as a name for C<for_name()>.

=head1 EXPORTS

=over 4

=item $bool = takes($type, $dialect, $name, $field)

Returns 1 if C<autotype> gives the field to the type, else 0. C<$field> is a
field record or a column type.

=item $db_type = column_for($type, $dialect, \%column_types)

Returns the column type written for a column of the type. The last argument is
optional.

=back

=cut

sub takes {
    my ($type, $dialect, $name, $field) = @_;
    $dialect = DBIx::QuickORM::Dialect->for_name($dialect) unless ref $dialect;
    $field   = $dialect->field_facts($field)               unless ref $field;
    return DBIx::QuickORM::Process::TypeMapper->new(dialect => $dialect, types => [$type])->orm_type_for($name, $field) ? 1 : 0;
}

sub column_for {
    my ($type, $dialect, $column_types) = @_;
    $dialect = DBIx::QuickORM::Dialect->for_name($dialect) unless ref $dialect;
    return DBIx::QuickORM::Process::TypeMapper->new(dialect => $dialect, column_types => $column_types)->db_type_for({name => 'c', type => $type});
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
