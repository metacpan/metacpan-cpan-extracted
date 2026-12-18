package Test2::Harness::UI::ORM::Table::Permission;
use strict;
use warnings;

our $VERSION = '0.001001';

use DBIx::QuickORM::DSL ':table';

table permissions => sub {
    type $_ => 'UUID' for qw/permission_id project_id user_id/;

    schema {
        column permission_id => sub { type 'UUID';         primary_key };
        column project_id    => sub { type 'UUID';         not_null; references 'projects' };
        column user_id       => sub { type 'UUID';         not_null; references 'users' };
        column updated       => sub { db_type 'timestamp'; not_null; default \'CURRENT_TIMESTAMP' };
        column cpan_batch    => sub { db_type 'bigint' };

        unique ['project_id', 'user_id'];

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::Permission - The permissions table.

=head1 DESCRIPTION

A user's permission on a project. Its schema is part of L<Test2::Harness::UI::ORM>.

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
