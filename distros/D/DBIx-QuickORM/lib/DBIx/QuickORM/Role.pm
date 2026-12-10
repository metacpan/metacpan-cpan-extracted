package DBIx::QuickORM::Role;
use strict;
use warnings;

our $VERSION = '0.000035';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Role - Namespace for the DBIx::QuickORM roles.

=head1 DESCRIPTION

The namespace the C<DBIx::QuickORM::Role::*> roles live under. This module
itself is internal to the distribution.

Compose these roles to extend the ORM:

=over 4

=item * L<DBIx::QuickORM::Role::SQLBuilder>

=item * L<DBIx::QuickORM::Role::WhereBuilder>

=item * L<DBIx::QuickORM::Role::Type>

=item * L<DBIx::QuickORM::Role::Row>

=item * L<DBIx::QuickORM::Role::LookupTable>

=back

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
