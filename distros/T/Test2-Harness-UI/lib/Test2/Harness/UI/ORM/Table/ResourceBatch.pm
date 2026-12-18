package Test2::Harness::UI::ORM::Table::ResourceBatch;
use strict;
use warnings;

our $VERSION = '0.001001';

use DBIx::QuickORM::DSL ':table';

table resource_batch => sub {
    type $_ => 'UUID' for qw/resource_batch_id run_id host_id/;

    schema {
        column resource_batch_id => sub { type 'UUID';            primary_key };
        column run_id            => sub { type 'UUID';            not_null; references 'runs' };
        column host_id           => sub { type 'UUID';            not_null; references 'hosts' };
        column stamp             => sub { db_type 'timestamp(4)'; not_null };

        add_index 'run_id' => {name => 'resource_batch_run'};

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::ResourceBatch - The resource_batch table.

=head1 DESCRIPTION

One sample of resource use, taken during a run on a host. Its schema is part of L<Test2::Harness::UI::ORM>.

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
