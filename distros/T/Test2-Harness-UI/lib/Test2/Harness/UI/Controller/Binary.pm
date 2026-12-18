package Test2::Harness::UI::Controller::Binary;
use strict;
use warnings;

our $VERSION = '0.001001';

use Test2::Harness::UI::Response qw/resp error/;
use Test2::Harness::Util qw/looks_like_uuid/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase;

sub title { 'Binary' }

sub handle {
    my $self = shift;
    my ($route) = @_;

    my $req = $self->{+REQUEST};
    my $res = resp(200);

    die error(404 => 'Missing route') unless $route;
    my $binary_id = $route->{binary_id};
    die error(404 => 'Invalid Route') unless $binary_id && looks_like_uuid($binary_id);

    my $binary = $self->find_uuid(binaries => $binary_id);

    die error(404 => 'No such binary file') unless $binary;

    my $filename = $binary->field('filename');

    $res->content_type('application/x-binary');

    my $safe_filename = $filename;
    $safe_filename =~ s/[\r\n]//g;

    if ($binary->field('is_image')) {
        $res->header('Content-Disposition' => "inline; filename=\"" . $safe_filename . "\"");
    }
    else {
        $res->header('Content-Disposition' => "attachment; filename=\"" . $safe_filename . "\"");
    }

    $res->body($binary->field('data'));
    return $res;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Binary - Sends a file attached to an event.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. Serves C</binary/:binary_id> with the stored
file, inline if it is an image and as a download otherwise.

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
