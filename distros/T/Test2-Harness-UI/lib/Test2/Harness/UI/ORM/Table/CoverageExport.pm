package Test2::Harness::UI::ORM::Table::CoverageExport;
use strict;
use warnings;

our $VERSION = '0.001000';

use DBIx::QuickORM::DSL ':table';

table coverage_exports => sub {
    # Databases built by older releases lack this table until its upgrade SQL is applied.
    elective;

    type $_ => 'UUID' for qw/run_id/;

    schema {
        column run_id    => sub { type 'UUID'; not_null; references 'runs', 'run_id', {on_delete => 'cascade'} };
        column chunk_ord => sub { db_type 'integer'; not_null };
        column data      => sub { db_type {postgresql => 'bytea', any_mysql => 'longblob', sqlite => 'blob'} };

        primary_key ['run_id', 'chunk_ord'];
    };
};

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::CoverageExport - The coverage_exports table.

=head1 DESCRIPTION

A finished run's coverage as the coverage route sends it, saved so the route
need not read the coverage rows again. Its schema is part of
L<Test2::Harness::UI::ORM>.

Rows C<1> to C<N> of a run hold its JSON lines in order, gzipped about 1 MB
at a time. A build keeps its chunks in memory and saves them all in one
transaction at its end, so a run has all of its chunks or none. It saves them
only if the run's C<has_coverage> is set. If another build saved first, the
insert fails on the key and this build's chunks are dropped. Both builds hold
the same lines.

The coverage delete clears C<has_coverage> first, then deletes the coverage
and the export. Readers send the export only while C<has_coverage> is set.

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
