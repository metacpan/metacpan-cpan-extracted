package Test2::Harness::UI::ORM::Row;
use strict;
use warnings;

our $VERSION = '0.001001';

use parent 'DBIx::QuickORM::Row';

sub utc_datetime {
    my $self = shift;
    my ($name) = @_;

    my $value = $self->field($name) // return undef;

    # A floating value is a UTC wall clock. Setting the zone keeps its wall clock, and converts a zoned value.
    return $value->datetime->set_time_zone('UTC');
}

sub export_data {
    my $self = shift;
    my ($names) = @_;

    my $fields = $self->qorm_table_record->{fields};
    $names //= [sort keys %$fields];

    my %out;
    for my $name (@$names) {
        my $type = $fields->{$name}->{orm_type} // '';
        $out{$name} = $type && $type->isa('DBIx::QuickORM::Type::UUID') ? $self->field($name) : $self->raw_field($name);
    }

    return \%out;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Row - The base class of every UI row.

=head1 DESCRIPTION

A L<DBIx::QuickORM::Row> with the UTC times and export data that the UI needs.

=head1 SYNOPSIS

    my $data = $orm->find(projects => $id)->TO_JSON;    # {project_id => '...', name => 'My-Dist', owner => undef}

=head1 ATTRIBUTES AND METHODS

=over 4

=item $dt = $row->utc_datetime($name)

Returns a new L<DateTime> of the field in UTC, or undef if the field is NULL.

    my $epoch = $run->utc_datetime('added')->epoch;

B<NOTES:>

=over 4

=item 1.

The UI stores every time in UTC. A value with no zone, as PostgreSQL and SQLite return them, is taken to be UTC.

=back

=item $hashref = $row->export_data

=item $hashref = $row->export_data(\@names)

Returns the named fields, or every field, in a new hashref for copying the row
to another database of any kind. UUIDs are strings and every other value is as
the database returned it, so JSON fields are JSON text.

    my $data = $run->export_data([qw/run_id status parameters/]);
    $other_orm->insert(runs => {%$data, user_id => $user_id, project_id => $project_id});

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
