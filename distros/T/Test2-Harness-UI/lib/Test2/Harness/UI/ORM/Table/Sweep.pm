package Test2::Harness::UI::ORM::Table::Sweep;
use strict;
use warnings;

our $VERSION = '0.001000';

use DBIx::QuickORM::DSL ':table';

table sweeps => sub {
    type $_ => 'UUID' for qw/sweep_id run_id/;

    schema {
        column sweep_id => sub { type 'UUID';            primary_key };
        column run_id   => sub { type 'UUID';            not_null; references 'runs', 'run_id', {on_delete => 'cascade'} };
        column name     => sub { db_type 'varchar(255)'; not_null };

        unique ['run_id', 'name'];

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::Sweep - The sweeps table.

=head1 DESCRIPTION

A record that a sweep pass already handled a run. Its schema is part of L<Test2::Harness::UI::ORM>.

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
