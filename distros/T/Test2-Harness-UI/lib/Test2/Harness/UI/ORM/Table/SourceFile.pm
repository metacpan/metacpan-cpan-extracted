package Test2::Harness::UI::ORM::Table::SourceFile;
use strict;
use warnings;

our $VERSION = '0.001000';

use DBIx::QuickORM::DSL ':table';

table source_files => sub {
    type $_ => 'UUID' for qw/source_file_id/;

    schema {
        column source_file_id => sub { type 'UUID'; primary_key };
        column filename => sub { db_type {postgresql => 'varchar(512)', any_mysql => 'varchar(512) CHARACTER SET utf8mb4', sqlite => 'varchar(512)'}; collate {any_mysql => 'utf8mb4_bin', any => undef}; not_null; unique };

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::SourceFile - The source_files table.

=head1 DESCRIPTION

A source file name that coverage refers to. Its schema is part of L<Test2::Harness::UI::ORM>.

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
