package Test2::Harness::UI::ORM::Table::CoverageManager;
use strict;
use warnings;

our $VERSION = '0.001000';

use DBIx::QuickORM::DSL ':table';

table coverage_manager => sub {
    type $_ => 'UUID' for qw/coverage_manager_id/;

    schema {
        column coverage_manager_id => sub { type 'UUID'; primary_key };
        column package => sub { db_type {postgresql => 'varchar(256)', any_mysql => 'varchar(256) CHARACTER SET utf8mb4', sqlite => 'varchar(256)'}; collate {any_mysql => 'utf8mb4_bin', any => undef}; not_null; unique };

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::CoverageManager - The coverage_manager table.

=head1 DESCRIPTION

A coverage manager package. Its schema is part of L<Test2::Harness::UI::ORM>.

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
