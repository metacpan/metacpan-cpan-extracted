package Test2::Harness::UI::ORM::Table::ApiKey;
use strict;
use warnings;

our $VERSION = '0.001001';

use DBIx::QuickORM::DSL ':table';

table api_keys => sub {
    type $_ => 'UUID' for qw/api_key_id user_id/;

    schema {
        column api_key_id => sub { type 'UUID';            primary_key };
        column user_id    => sub { type 'UUID';            not_null; references 'users' };
        column name       => sub { db_type 'varchar(128)'; not_null };
        column value      => sub { db_type 'varchar(36)';  not_null; unique };
        column status     => sub { enum 'api_key_status';  not_null; default 'active' };

        add_index 'user_id' => {name => 'api_key_user'};

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::ApiKey - The api_keys table.

=head1 DESCRIPTION

An API key a user uploads with. Its schema is part of L<Test2::Harness::UI::ORM>.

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
