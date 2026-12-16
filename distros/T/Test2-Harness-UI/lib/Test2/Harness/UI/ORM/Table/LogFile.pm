package Test2::Harness::UI::ORM::Table::LogFile;
use strict;
use warnings;

our $VERSION = '0.001000';

use DBIx::QuickORM::DSL ':table';

table log_files => sub {
    type $_ => 'UUID' for qw/log_file_id/;

    schema {
        column log_file_id => sub { type 'UUID';    primary_key };
        column name        => sub { db_type 'text'; not_null };
        column local_file  => sub { db_type 'text' };
        column data        => sub { db_type {postgresql => 'bytea', any_mysql => 'longblob', sqlite => 'blob'} };

        check \'local_file IS NOT NULL OR data IS NOT NULL';

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::LogFile - The log_files table.

=head1 DESCRIPTION

An uploaded log, kept in the database or as a local file. Its schema is part of L<Test2::Harness::UI::ORM>.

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
