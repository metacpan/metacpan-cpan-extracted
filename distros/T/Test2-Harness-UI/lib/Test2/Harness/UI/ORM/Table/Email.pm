package Test2::Harness::UI::ORM::Table::Email;
use strict;
use warnings;

our $VERSION = '0.001001';

use DBIx::QuickORM::DSL ':table';

table email => sub {
    type $_ => 'UUID' for qw/email_id user_id/;

    schema {
        column email_id => sub { type 'UUID'; primary_key };
        column user_id  => sub { type 'UUID';                                                                     not_null;                                   references 'users' };
        column local    => sub { db_type {postgresql => 'citext', any_mysql => 'varchar(128)', sqlite => 'text'}; collate {sqlite => 'NOCASE', any => undef}; not_null };
        column domain   => sub { db_type {postgresql => 'citext', any_mysql => 'varchar(128)', sqlite => 'text'}; collate {sqlite => 'NOCASE', any => undef}; not_null };
        column verified => sub { db_type 'boolean';                                                               not_null;                                   default \'FALSE' };

        unique ['local', 'domain'];

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::Email - The email table.

=head1 DESCRIPTION

An email address of a user. Its schema is part of L<Test2::Harness::UI::ORM>.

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
