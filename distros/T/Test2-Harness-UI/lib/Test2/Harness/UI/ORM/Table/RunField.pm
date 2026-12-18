package Test2::Harness::UI::ORM::Table::RunField;
use strict;
use warnings;

our $VERSION = '0.001001';

use DBIx::QuickORM::DSL ':table';

table run_fields => sub {
    type $_ => 'UUID' for qw/run_field_id run_id/;
    type $_ => 'JSON' for qw/data/;

    schema {
        column run_field_id => sub { type 'UUID';            primary_key };
        column run_id       => sub { type 'UUID';            not_null; references 'runs', 'run_id', {on_delete => 'cascade'} };
        column name         => sub { db_type 'varchar(255)'; not_null };
        column data         => sub { type 'JSON' };
        column details      => sub { db_type 'text' };
        column raw          => sub { db_type 'text' };
        column link         => sub { db_type 'text' };

        unique ['run_id', 'name'];
        add_index 'name' => {name => 'run_fields_name'};

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::RunField - The run_fields table.

=head1 DESCRIPTION

A named field a run reports, such as its coverage data. Its schema is part of L<Test2::Harness::UI::ORM>.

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
