package Test2::Harness::UI::Controller::Coverage;
use strict;
use warnings;

our $VERSION = '0.001000';

use Test2::Harness::Util qw/looks_like_uuid/;
use Test2::Harness::UI::Response qw/resp error/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase;

sub title { 'Coverage' }

sub handle {
    my $self = shift;
    my ($route) = @_;

    my $req = $self->{+REQUEST};
    my $res = resp(200);

    die error(404 => 'Missing route') unless $route;
    my $source   = $route->{source} or die error(404 => 'No source');
    my $username = $route->{user};

    # /coverage/:source/delete arrives as the user 'delete'.
    my $delete = 0;
    if ($username && $username eq 'delete') {
        $delete   = 1;
        $username = undef;
    }

    my $run;
    if (my $project = $self->orm->handle('projects')->where({name => $source})->first) {
        $run = $project->last_covered_run(user => $username);
    }
    else {
        die error(404 => 'Invalid Run') unless looks_like_uuid($source);
        $run = $self->find_uuid(runs => $source) or die error(404 => 'Invalid Run');
    }

    die error(404) unless $run;

    if ($delete) {
        die error(401 => 'Login required') unless $req->user;
        # has_coverage is cleared first, and from then on no request sends an export of this coverage. A build already past
        # its has_coverage check may still save its chunks, which no later request sends.
        $run->update({has_coverage => 0});
        $run->follow_fk('coverage')->delete;
        $run->delete_coverage_export;
    }
    else {
        my $next = $run->coverage_jsonl;

        my $done = 0;
        $res->stream(
            content_type => 'application/x-jsonl; charset=utf-8',
            cache        => 0,
            headers      => ["content-disposition" => 'attachment; filename="coverage.jsonl"'],

            done => sub { $done },

            fetch => sub {
                my $text = $next->();
                return $text if defined $text;
                $done = 1;
                return;
            },
        );
    }

    return $res;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Coverage - Sends or deletes a run's coverage data.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. C<:source> is a run id, or a project name for
the project's latest run with coverage, by C<:user> when given.

=over 4

=item C</coverage/:source>

=item C</coverage/:source/:user>

Streams the coverage as JSON lines, downloaded as F<coverage.jsonl>, from
C<coverage_jsonl()> on the run (L<Test2::Harness::UI::ORM::Table::Run>). A
finished run's lines are saved the first time they are sent, so later
requests do not read the coverage rows again.

=item C</coverage/:source/delete>

Deletes the run's coverage, and its saved lines, instead. Requires a logged-in user. This is the
C<:user> form with the name C<delete>, so a user named C<delete> cannot be
looked up here.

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
