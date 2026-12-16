package Test2::Harness::UI::Controller::Run;
use strict;
use warnings;

our $VERSION = '0.001000';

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

    my $run;

    if ($self->{+CONFIG}->single_run) {
        $run = $self->orm->handle('runs')->where({user_id => $user->field('user_id')})->one or die error(404 => 'Invalid run');
    }
    else {
        my $it = $route->{id} or die error(404 => 'No id');
        die error(404 => 'Invalid run id') unless looks_like_uuid($it);
        $run = $self->find_uuid(runs => $it) or die error(404 => 'Invalid Run');
    }

    if (my $act = $route->{action}) {
        die error(401 => 'Login required') unless $user;

        if ($act eq 'pin_toggle') {
            $run->update({pinned => $run->raw_field('pinned') ? 0 : 1});
        }
        elsif ($act eq 'parameters') {
            $res->content_type('application/json');
            $res->raw_body($run->field('parameters'));
            return $res;
        }
        elsif ($act eq 'cancel') {
            $run->update({status => 'canceled'});
        }
        elsif ($act eq 'delete') {
            die error(400 => "Cannot delete a pinned run") if $run->raw_field('pinned');

            $self->delete_run($run);
        }
    }

    $res->content_type('application/json');
    $res->raw_body($run);
    return $res;
}

sub delete_run {
    my $self = shift;
    my ($run) = @_;

    my $orm         = $self->orm;
    my $log_file_id = $run->field('log_file_id');

    $orm->txn(sub {
        $orm->handle('coverage_exports')->where({run_id => $run->field('run_id')})->delete if $orm->has_coverage_exports;
        $run->follow_fk('coverage')->delete;
        $run->follow_fk('reporting')->delete;

        my @batches = map { $_->field('resource_batch_id') } $run->follow_fk('resource_batch')->fields(['resource_batch_id'])->all;
        if (@batches) {
            $orm->handle('resources')->where({resource_batch_id => {-in => \@batches}})->delete;
            $orm->handle('resource_batch')->where({resource_batch_id => {-in => \@batches}})->delete;
        }

        my @jobs = map { $_->field('job_key') } $run->follow_fk('jobs')->fields(['job_key'])->all;
        if (@jobs) {
            my $events = $orm->handle('events')->where({job_key => {-in => \@jobs}});

            my @with_binary = map { $_->field('event_id') } $events->and({has_binary => 1})->fields(['event_id'])->all;
            $orm->handle('binaries')->where({event_id => {-in => \@with_binary}})->delete if @with_binary;

            $events->delete;
            $orm->handle('job_fields')->where({job_key => {-in => \@jobs}})->delete;
            $run->follow_fk('jobs')->delete;
        }

        $run->follow_fk('run_fields')->delete;
        $run->follow_fk('sweeps')->delete;

        # A row read before the transaction cannot be deleted in it, so the run is deleted by its id.
        $orm->handle('runs')->where({run_id => $run->field('run_id')})->delete;
        $orm->handle('log_files')->where({log_file_id => $log_file_id})->delete if $log_file_id;
    });
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Run - Returns, pins, cancels, or deletes a run.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. Each route returns the run as JSON.

=over 4

=item C</run/:id>

Returns the run.

=item C</run/:id/pin>

Pins the run so the sweeper keeps it, or unpins it.

=item C</run/:id/cancel>

Marks the run canceled.

=item C</run/:id/delete>

Deletes the run and all its data, including its log file, in one
transaction. A pinned run cannot be deleted.

=item C</run/:id/parameters>

Returns the yath parameters of the run in place of the run.

=back

=head1 NOTES

=over 4

=item 1.

Every route but C</run/:id> requires a logged-in user.

=item 2.

In single-run mode the routes ignore C<:id> and act on the only run.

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
