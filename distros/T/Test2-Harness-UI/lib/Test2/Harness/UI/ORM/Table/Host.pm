package Test2::Harness::UI::ORM::Table::Host;
use strict;
use warnings;

our $VERSION = '0.001000';

use DBIx::QuickORM::DSL ':table';

table hosts => sub {
    type $_ => 'UUID' for qw/host_id/;

    schema {
        column host_id => sub { type 'UUID'; primary_key };
        column hostname => sub { db_type 'varchar(512)'; not_null; unique };

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::Host - The hosts table.

=head1 DESCRIPTION

A machine that ran tests. Its schema is part of L<Test2::Harness::UI::ORM>.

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
