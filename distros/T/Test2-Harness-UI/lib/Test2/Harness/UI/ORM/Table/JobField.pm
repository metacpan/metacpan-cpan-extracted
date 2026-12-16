package Test2::Harness::UI::ORM::Table::JobField;
use strict;
use warnings;

our $VERSION = '0.001000';

use DBIx::QuickORM::DSL ':table';

table job_fields => sub {
    type $_ => 'UUID' for qw/job_field_id job_key/;
    type $_ => 'JSON' for qw/data/;

    schema {
        column job_field_id => sub { type 'UUID';            primary_key };
        column job_key      => sub { type 'UUID';            not_null; references 'jobs', 'job_key', {on_delete => 'cascade'} };
        column name         => sub { db_type 'varchar(512)'; not_null };
        column data         => sub { type 'JSON' };
        column details      => sub { db_type 'text' };
        column raw          => sub { db_type 'text' };
        column link         => sub { db_type 'text' };

        unique ['job_key', 'name'];

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::JobField - The job_fields table.

=head1 DESCRIPTION

A named field a job reports. Its schema is part of L<Test2::Harness::UI::ORM>.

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
