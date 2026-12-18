package Test2::Harness::UI::Controller::Job;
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
    my $it  = $route->{job} or die error(404 => 'No job uuid');
    my $try = $route->{try};

    my $job = $self->find_job($it, $try) // die error(404 => 'Invalid Job');

    $self->{+TITLE} = 'Job: ' . ($job->file || $job->field('name')) . ' - ' . $job->field('job_id') . '+' . $job->field('job_try');

    $res->content_type('application/json');
    $res->raw_body($job);
    return $res;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Job - Returns a job.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. Serves C</job/:job> and C</job/:job/:try> with
the job as JSON. C<:job> is a job key, or a job id for its latest try. With
C<:try> it is a job id, and C<-1> means the latest try.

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
