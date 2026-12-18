package Test2::Harness::UI::ORM::Table::Reporting;
use strict;
use warnings;

our $VERSION = '0.001001';

use DBIx::QuickORM::DSL ':table';

table reporting => sub {
    type $_ => 'UUID' for qw/reporting_id project_id run_id user_id job_key test_file_id event_id/;

    schema {
        column reporting_id => sub { type 'UUID';      primary_key };
        column run_ord      => sub { db_type 'bigint'; not_null };
        column job_try      => sub { db_type 'integer' };
        column subtest      => sub { db_type 'varchar(512)' };
        column duration     => sub { db_type 'double precision'; not_null };
        column fail         => sub { db_type 'smallint'; not_null; default 0 };
        column pass         => sub { db_type 'smallint'; not_null; default 0 };
        column retry        => sub { db_type 'smallint'; not_null; default 0 };
        column abort        => sub { db_type 'smallint'; not_null; default 0 };
        column project_id   => sub { type 'UUID';        not_null; references 'projects' };
        column run_id       => sub { type 'UUID';        not_null; references 'runs' };
        column user_id      => sub { type 'UUID';        not_null; references 'users' };
        column job_key      => sub { type 'UUID';        references 'jobs' };
        column test_file_id => sub { type 'UUID';        references 'test_files' };
        column event_id     => sub { type 'UUID';        references 'events', 'event_id', {on_delete => 'set null'} };

        add_index 'user_id'                                                         => {name => 'reporting_user'};
        add_index ['project_id', 'user_id']                                         => {name => 'reporting_b'};
        add_index ['project_id', 'test_file_id', 'subtest']                         => {name => 'reporting_c'};
        add_index 'job_key'                                                         => {name => 'reporting_job'};
        add_index ['run_id', 'test_file_id', 'subtest', 'pass', 'fail', 'duration'] => {name => 'reporting_run_analytics'};
        add_index 'event_id'                                                        => {name => 'reporting_event'};
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::Reporting - The reporting table.

=head1 DESCRIPTION

Summary rows for the project reports: one per job and per subtest. Its schema is part of L<Test2::Harness::UI::ORM>.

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
