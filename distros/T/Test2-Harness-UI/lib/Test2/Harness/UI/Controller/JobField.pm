package Test2::Harness::UI::Controller::JobField;
use strict;
use warnings;

our $VERSION = '0.001001';

use List::Util qw/max/;
use Text::Xslate(qw/mark_raw/);
use Test2::Harness::UI::Util qw/share_dir/;
use Test2::Harness::UI::Response qw/resp error/;
use Test2::Harness::Util qw/looks_like_uuid/;
use Test2::Harness::Util::JSON qw/encode_json decode_json/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase qw/<title/;

sub handle {
    my $self = shift;
    my ($route) = @_;

    my $req = $self->{+REQUEST};

    my $res  = resp(200);
    my $user = $req->user;

    die error(404 => 'Missing route') unless $route;

    my $it = $route->{id} or die error(404 => 'No id');
    die error(404 => 'Invalid id') unless looks_like_uuid($it);

    my $field = $self->find_uuid(job_fields => $it) or die error(404 => 'Invalid Field');

    if (my $act = $route->{action}) {
        die error(401 => 'Login required') unless $user;
        if ($act eq 'delete') {
            $field->delete;
        }
    }

    $res->content_type('application/json');
    $res->raw_body($field);
    return $res;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::JobField - Returns or deletes a job field.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. Serves C</job/field/:id> with the job field as
JSON. C</job/field/:id/delete> deletes the field first, and requires a
logged-in user.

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
