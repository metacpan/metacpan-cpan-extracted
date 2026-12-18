package Test2::Harness::UI::Controller::Download;
use strict;
use warnings;

our $VERSION = '0.001001';

use List::Util qw/max/;
use Text::Xslate(qw/mark_raw/);
use Test2::Harness::UI::Util qw/share_dir/;
use Test2::Harness::UI::Response qw/resp error/;
use Test2::Harness::Util::JSON qw/encode_json decode_json/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase qw/<title/;

sub handle {
    my $self = shift;
    my ($route) = @_;

    my $req = $self->{+REQUEST};

    my $res = resp(200);

    my $user = $req->user;

    die error(404 => 'Missing route') unless $route;

    my $run;

    if ($self->{+CONFIG}->single_run) {
        $run = $self->orm->handle('runs')->where({user_id => $user->field('user_id')})->one or die error(404 => 'Invalid run');
    }
    else {
        my $it = $route->{id} or die error(404 => 'No id');
        $run = $self->find_uuid(runs => $it) or die error(404 => 'Invalid Run');
    }

    my $log  = $run->follow_fk('log_files')->only or die error(404 => 'No log file');
    my $name = $log->field('name');
    my $type = $name =~ m/\.bz2/ ? 'application/x-bzip2' : 'application/gzip';

    $res->content_type($type);
    my $safe_name = $name;
    $safe_name =~ s/[\r\n]//g;
    $res->header('Content-Disposition' => "attachment; filename=\"" . $safe_name . "\"");
    $res->body($log->field('data'));
    return $res;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Download - Sends a run's uploaded log file.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. Serves C</download/:id> with the log file of
the run as a download. In single-run mode it ignores C<:id> and sends the log
of the only run.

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
