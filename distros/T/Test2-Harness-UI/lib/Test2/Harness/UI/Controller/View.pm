package Test2::Harness::UI::Controller::View;
use strict;
use warnings;

our $VERSION = '0.001001';

use Text::Xslate(qw/mark_raw/);
use Test2::Harness::UI::Util qw/share_dir/;
use Test2::Harness::UI::Response qw/resp error/;
use Test2::Harness::Util qw/looks_like_uuid/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase qw/<title/;

sub handle {
    my $self = shift;
    my ($route) = @_;

    $self->{+TITLE} = 'YathUI';

    my $req = $self->{+REQUEST};

    my $res = resp(200);
    $res->add_css('view.css');
    $res->add_js('runtable.js');
    $res->add_js('jobtable.js');
    $res->add_js('eventtable.js');
    $res->add_js('filter.js');
    $res->add_js('view.js');

    my $orm = $self->orm;

    my $id     = $route->{id};
    my $uuid   = looks_like_uuid($id) ? $id : undef;
    my $run_id = $route->{run_id};
    my ($project, $user);

    if ($id) {
        $project = $orm->handle('projects')->where({name => $id})->first || $self->find_uuid(projects => $uuid);

        if ($project) {
            $uuid = $project->field('project_id');
            $self->{+TITLE} .= ">" . $project->field('name');
        }
        else {
            $user = $orm->handle('users')->where({username => $id})->first || $self->find_uuid(users => $uuid);

            if ($user) {
                $uuid = $user->field('user_id');
                $self->{+TITLE} .= ">" . $user->field('username');
            }
            else {
                $run_id //= $uuid;
            }
        }
    }

    if ($run_id) {
        my $run = $self->find_uuid(runs => $run_id) or die error(404 => 'Invalid Run');
        $run_id = $run->field('run_id');
        $self->{+TITLE} .= ">" . $run->follow_fk('projects')->only->field('name');
    }

    my $job_uuid = $route->{job};
    my $job_try  = $route->{try};

    if ($job_uuid) {
        my $job = $self->find_job($job_uuid, $job_try) or die error(404 => 'Invalid Job');
        $self->{+TITLE} .= ">" . ($job->shortest_file // 'HARNESS');
    }

    my $tx = Text::Xslate->new(path => [share_dir('templates')]);

    my $base_uri = $req->base->as_string;
    my $poll_uri = join '/' => $base_uri . 'poll', grep { length $_ } ($uuid // $run_id), $job_uuid, $job_try;

    # A run list gets the filter bar, with a project or user page's own name in its selector.
    my $filters;
    unless ($run_id) {
        $filters                 = {kind => '', name => ''};
        @$filters{qw/kind name/} = (project => $project->field('name'))  if $project;
        @$filters{qw/kind name/} = (user    => $user->field('username')) if $user;
    }

    my $content = $tx->render(
        'view.tx',
        {
            base_uri => $req->base->as_string,
            user     => $req->user,
            poll_uri => $poll_uri,
            filters  => $filters,
            run_list => $run_id ? 0 : 1,
        }
    );

    $res->raw_body($content);
    return $res;
}

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::View - The main page, for runs, jobs, and events.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. Returns the HTML page, which loads its data
from the matching C</poll> route (L<Test2::Harness::UI::Controller::Poll>).

=over 4

=item C</>

=item C</view>

The latest runs.

=item C</view/:id>

C<:id> is a project or user by name or id, for their runs, or a run id.

=item C</view/:run_id/:job>

=item C</view/:run_id/:job/:try>

A job of the run, with its events.

=back

The run lists (C</>, C</view>, and C</view/:id> for a project or user) carry a
filter bar. Its filters go in the page's query string, as the same parameters
C</poll> takes, so links and reloads keep them.

    /view/proj?user=alice&branch=main&from=2026-12-01&to=2026-12-04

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
