package Test2::Harness::UI::ORM::Table::Resource;
use strict;
use warnings;

our $VERSION = '0.001001';

use DBIx::QuickORM::DSL ':table';

table resources => sub {
    type $_ => 'UUID' for qw/resource_id resource_batch_id/;
    type $_ => 'JSON' for qw/data/;

    schema {
        column resource_id       => sub { type 'UUID';            primary_key };
        column resource_batch_id => sub { type 'UUID';            not_null; references 'resource_batch', 'resource_batch_id', {on_delete => 'cascade'} };
        column batch_ord         => sub { db_type 'integer';      not_null };
        column module            => sub { db_type 'varchar(512)'; not_null };
        column data              => sub { type 'JSON';            not_null };

        unique ['resource_batch_id', 'batch_ord'];

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::Resource - The resources table.

=head1 DESCRIPTION

One module's resource data in a resource batch. Its schema is part of L<Test2::Harness::UI::ORM>.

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
