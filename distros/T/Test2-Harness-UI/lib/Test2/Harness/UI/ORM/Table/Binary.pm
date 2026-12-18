package Test2::Harness::UI::ORM::Table::Binary;
use strict;
use warnings;

our $VERSION = '0.001001';

use DBIx::QuickORM::DSL ':table';

table binaries => sub {
    type $_ => 'UUID' for qw/binary_id event_id/;

    schema {
        column binary_id   => sub { type 'UUID';            primary_key };
        column event_id    => sub { type 'UUID';            not_null; references 'events', 'event_id', {on_delete => 'cascade'} };
        column filename    => sub { db_type 'varchar(512)'; not_null };
        column description => sub { db_type 'text' };
        column is_image    => sub { db_type 'boolean'; not_null; default \'FALSE' };
        column data        => sub { db_type {postgresql => 'bytea', any_mysql => 'longblob', sqlite => 'blob'}; not_null };

        add_index 'event_id' => {name => 'binaries_event'};
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::Binary - The binaries table.

=head1 DESCRIPTION

A file attached to an event. Its schema is part of L<Test2::Harness::UI::ORM>.

=head1 SOURCE

The source code repository for Test2-Harness-UI can be found at
L<https://github.com/Test-More/Test2-Harness-UI/>.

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
