package Test2::Harness::UI::ORM::Table::Coverage;
use strict;
use warnings;

our $VERSION = '0.001000';

use DBIx::QuickORM::DSL qw/:table :row/;

table coverage => sub {
    type $_ => 'UUID' for qw/coverage_id run_id test_file_id source_file_id source_sub_id coverage_manager_id job_key/;
    type $_ => 'JSON' for qw/metadata/;

    schema {
        column coverage_id         => sub { type 'UUID'; primary_key };
        column run_id              => sub { type 'UUID'; not_null; references 'runs' };
        column test_file_id        => sub { type 'UUID'; not_null; references 'test_files' };
        column source_file_id      => sub { type 'UUID'; not_null; references 'source_files' };
        column source_sub_id       => sub { type 'UUID'; not_null; references 'source_subs' };
        column coverage_manager_id => sub { type 'UUID'; references 'coverage_manager' };
        column job_key             => sub { type 'UUID'; references 'jobs' };
        column metadata            => sub { type 'JSON' };

        unique ['run_id', 'test_file_id', 'source_file_id', 'source_sub_id', 'job_key'];
        add_index ['source_file_id', 'source_sub_id']           => {name => 'coverage_from_source'};
        add_index ['run_id', 'source_file_id', 'source_sub_id'] => {name => 'coverage_from_run_source'};
        add_index 'job_key'                                     => {name => 'coverage_from_job'};

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

row {
    parent 'Test2::Harness::UI::ORM::Row';
};

no DBIx::QuickORM::DSL;

sub human_fields {
    my $self = shift;

    return {
        test_file   => $self->test_filename,
        source_file => $self->source_filename,
        source_sub  => $self->source_subname,
        manager     => $self->manager_package,
        metadata    => $self->field('metadata') // ['*'],
    };
}

sub test_filename   { $_[0]->follow_fk('test_files')->only->field('filename') }
sub source_filename { $_[0]->follow_fk('source_files')->only->field('filename') }
sub source_subname  { $_[0]->follow_fk('source_subs')->only->field('subname') }

sub manager_package {
    my $self    = shift;
    my $manager = $self->follow_fk('coverage_manager')->only or return undef;
    return $manager->field('package');
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::Coverage - The coverage table.

=head1 DESCRIPTION

One source sub that one test covered in a run. Its schema is part of L<Test2::Harness::UI::ORM>.

=head1 SYNOPSIS

    my $fields = $coverage->human_fields;    # {test_file => 't/foo.t', source_file => 'lib/Foo.pm', ...}

Over many rows, C<expanded_coverages()> in L<Test2::Harness::UI::ORM::Table::Run>
reads the names in the same query instead.

=head1 ATTRIBUTES AND METHODS

=over 4

=item $filename = $coverage->test_filename

Returns the name of the test file.

=item $filename = $coverage->source_filename

Returns the name of the source file.

=item $subname = $coverage->source_subname

Returns the name of the source sub.

=item $package = $coverage->manager_package

Returns the coverage manager's package, or undef if there is none.

=item $hashref = $coverage->human_fields

Returns C<test_file>, C<source_file>, C<source_sub>, C<manager>, and
C<metadata>, which is C<['*']> when the row has none.

=back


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
