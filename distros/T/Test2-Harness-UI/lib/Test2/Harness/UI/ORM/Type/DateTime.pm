package Test2::Harness::UI::ORM::Type::DateTime;
use strict;
use warnings;

our $VERSION = '0.001000';

use parent 'DBIx::QuickORM::Type::DateTime';

sub TO_JSON {
    my $class = shift;
    my $raw   = pop;
    return $raw unless defined $raw;

    # A floating value is a UTC wall clock. Setting the zone keeps its wall clock, and converts a zoned value.
    return $class->inflate($raw, @_)->datetime->set_time_zone('UTC')->iso8601 . 'Z';
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Type::DateTime - The UI's date and time type, sent to browsers as UTC.

=head1 DESCRIPTION

A L<DBIx::QuickORM::Type::DateTime> whose JSON form is always UTC. The UI
stores every time in UTC, in columns with no time zone.

=head1 SYNOPSIS

    my $json = $orm->find(runs => $id)->TO_JSON;    # {added => '2026-01-02T03:04:05Z', ...}

=head1 ATTRIBUTES AND METHODS

=over 4

=item $text = $type->TO_JSON(\%field, $conn, $raw)

Converts the stored value into UTC C<YYYY-MM-DDTHH:MM:SSZ> text, or returns
undef for NULL.

B<Arguments:>

=over 4

=item 1.

\%field - Required: The field's record.

=item 2.

$conn - Required: The L<DBIx::QuickORM::Connection>.

=item 3.

$raw - Required: The value as the database returned it.

=back

B<NOTES:>

=over 4

=item 1.

A value with no zone, as PostgreSQL and SQLite return them, is taken to be UTC.

=item 2.

Fractional seconds are dropped.

=back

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
