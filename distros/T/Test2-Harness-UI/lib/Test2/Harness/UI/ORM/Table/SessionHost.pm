package Test2::Harness::UI::ORM::Table::SessionHost;
use strict;
use warnings;

our $VERSION = '0.001000';

use DBIx::QuickORM::DSL ':table';

table session_hosts => sub {
    type $_ => 'UUID' for qw/session_host_id session_id user_id/;

    schema {
        column session_host_id => sub { type 'UUID'; primary_key };
        column session_id      => sub { type 'UUID'; not_null; references 'sessions' };
        column user_id         => sub { type 'UUID'; references 'users' };
        column created         => sub { db_type 'timestamp'; not_null; default \'CURRENT_TIMESTAMP' };
        column accessed        => sub { db_type 'timestamp'; not_null; default \'CURRENT_TIMESTAMP' };
        column address         => sub { db_type {any_mysql => 'varchar(128)', any => 'text'}; not_null };
        column agent           => sub { db_type {any_mysql => 'varchar(128)', any => 'text'}; not_null };

        unique ['session_id', 'address', 'agent'];

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::SessionHost - The session_hosts table.

=head1 DESCRIPTION

One address and user agent that used a session. Its schema is part of L<Test2::Harness::UI::ORM>.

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
