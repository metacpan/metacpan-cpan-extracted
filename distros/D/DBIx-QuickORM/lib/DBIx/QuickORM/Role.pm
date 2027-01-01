package DBIx::QuickORM::Role;
use strict;
use warnings;

our $VERSION = '0.000042';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Role - Namespace for the DBIx::QuickORM roles.

=head1 DESCRIPTION

This module is internal to the distribution. It holds the namespace for the
C<DBIx::QuickORM::Role::*> roles.

Compose these roles to extend the ORM:

=over 4

=item * L<DBIx::QuickORM::Role::SQLBuilder> - For SQL builders.

=item * L<DBIx::QuickORM::Role::WhereBuilder> - For where builders.

=item * L<DBIx::QuickORM::Role::Type> - For field types.

=item * L<DBIx::QuickORM::Role::Row> - For row classes.

=item * L<DBIx::QuickORM::Role::LookupTable> - For lookup tables.

=item * L<DBIx::QuickORM::Role::Dialect::Returning> - For dialects of databases that have C<RETURNING>.

=item * L<DBIx::QuickORM::Role::Dialect::DriverTransactions> - For dialects whose transactions open and end through the driver.

=back

Dialects and field types already compose L<DBIx::QuickORM::Role::TypeInfo>. To add entries to the type map of a dialect or a type, call C<append_type_info()> on its class.

L<DBIx::QuickORM::Role::Source> is internal.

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
