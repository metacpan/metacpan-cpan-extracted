package Test2::Harness::UI::Queries;
use strict;
use warnings;

our $VERSION = '0.001000';

use Carp qw/croak/;

use Object::HashBase qw/<config/;

sub init {
    my $self = shift;

    croak "'config' is a required attribute"
        unless $self->{+CONFIG};
}

sub projects {
    my $self = shift;

    my @rows = $self->{+CONFIG}->orm->handle('projects')->fields(['name'])->order_by({-asc => 'name'})->data_only->all;
    return [map { $_->{name} } @rows];
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Queries - Named queries for the web UI.

=head1 DESCRIPTION

Holds the queries the C</query/:name> route may run
(L<Test2::Harness::UI::Controller::Query>). The upload page uses it too.

=head1 SYNOPSIS

    use Test2::Harness::UI::Queries;

    my $names = Test2::Harness::UI::Queries->new(config => $config)->projects;

=head1 ATTRIBUTES AND METHODS

=over 4

=item $config = $queries->config

Returns the L<Test2::Harness::UI::Config>.

=item $names = $queries->projects

Returns an arrayref of every project name, sorted.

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
