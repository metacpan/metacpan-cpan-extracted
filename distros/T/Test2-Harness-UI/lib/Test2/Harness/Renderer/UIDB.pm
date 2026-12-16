package Test2::Harness::Renderer::UIDB;
use strict;
use warnings;

use Carp qw/croak/;
use Sys::Hostname qw/hostname/;

use DateTime;

use Time::HiRes qw/time/;
use Scalar::Util qw/refaddr/;
use Test2::Harness::UI::Config;
use Test2::Harness::UI::RunProcessor;
use Test2::Harness::Runner::State;
use Test2::Harness::UI::Util qw/config_from_settings/;
use Test2::Harness::Util::JSON qw/encode_json/;

use Test2::Harness::Util qw/mod2file/;

our $VERSION = '0.001000';

use parent 'Test2::Harness::Renderer';
use Test2::Harness::Util::HashBase qw{
    <run
    <processor
    <config
    <dbh
    <project
    <user
    <finished
    +links

    +resources +resource_interval +state +host

    <last_resource_stamp

    +pid
};

# Renderers whose run started but never reached finish(). yath 1.x calls finish() at the end of every run that
# ends normally, and has no hook for a run that ends with an exception, so END marks those runs broken while the
# renderer and its database connection are still whole.
my %UNFINISHED;

END { $_->_end_unfinished for values %UNFINISHED }

sub init {
    my $self = shift;

    my $settings = $self->settings;

    my $yath = $settings->yathui;
    $self->{+PROJECT} //= $yath->project || die "The yathui-project option is required.\n";
    $self->{+USER}    //= $yath->user    || die "The yathui-user option is required.\n";

    my $config = $self->{+CONFIG} //= config_from_settings($settings);

    $config->orm;    # connect now, so a bad database setting fails before the run starts

    STDOUT->autoflush(1);
    print $self->links;
}

sub step {
    my $self = shift;

    $self->send_resources();
}

sub resource_interval {
    my $self = shift;
    return $self->{+RESOURCE_INTERVAL} //= $self->settings->yathui->resources;
}

sub state {
    my $self = shift;

    return $self->{+STATE} if $self->{+STATE};

    my $settings = $self->settings;

    return $self->{+STATE} = Test2::Harness::Runner::State->new(
        observe   => 1,
        job_count => $settings->runner->job_count // 1,
        workdir   => $settings->workspace->workdir,
    );
}

sub resources {
    my $self = shift;
    return $self->{+RESOURCES} if $self->{+RESOURCES};

    my $state = $self->state;
    $state->poll;

    return $self->{+RESOURCES} = [grep { $_ && $_->can('status_data') } @{$state->resources}];
}

sub send_resources {
    my $self = shift;

    return unless $self->{+RUN};

    my $interval  = $self->resource_interval or return;
    my $resources = $self->resources         or return;
    return unless @$resources;

    my $stamp = time;

    if (my $last = $self->{+LAST_RESOURCE_STAMP}) {
        my $delta = $stamp - $last;
        return unless $delta >= $interval;
    }

    unless (eval { $self->_send_resources($stamp => $resources); 1 }) {
        my $err = $@;
        warn "Non fatal error, could not send resource info to YathUI: $err";
        return;
    }

    return $self->{+LAST_RESOURCE_STAMP} = $stamp;
}

sub host {
    my $self = shift;
    return $self->{+HOST} //= $self->{+CONFIG}->orm->find_or_insert(hosts => {hostname => hostname()}, by => ['hostname']);
}

sub _send_resources {
    my $self = shift;
    my ($stamp, $resources) = @_;

    my $orm     = $self->{+CONFIG}->orm;
    my $run_id  = $self->settings->run->run_id;
    my $host_id = $self->host->field('host_id');

    $self->state->poll;

    my $dt_stamp = DateTime->from_epoch(epoch => $stamp, time_zone => 'UTC');

    my $batch = $orm->insert(
        resource_batch => {
            run_id  => $run_id,
            host_id => $host_id,
            stamp   => $dt_stamp,
        }
    );
    my $batch_id = $batch->field('resource_batch_id');

    my $ord = 0;

    my @items;
    for my $res (@$resources) {
        my $data = $res->status_data or next;

        my $item = {
            resource_batch_id => $batch_id,
            batch_ord         => $ord++,
            module            => ref($res) || $res,
            data              => encode_json($data),
        };

        push @items => $item;
    }

    $orm->insert_many(resources => \@items);

    return;
}

sub links {
    my $self = shift;
    return $self->{+LINKS} if defined $self->{+LINKS};

    if (my $url = $self->settings->yathui->url) {
        $self->{+LINKS} = "\nThis run can be reviewed at: $url/view/" . $self->settings->run->run_id . "\n\n";
    }

    return $self->{+LINKS} //= "";
}

sub signal {
    my $self = shift;
    my ($sig) = @_;

    $self->{+PROCESSOR}->set_signal($sig) if $self->{+PROCESSOR};

    $self->_update_run({status => 'canceled', error => "Canceled with signal '$sig'"});
}

# The processor writes the run by its id, so the run row may be stale.
sub _update_run {
    my $self = shift;
    my ($changes) = @_;

    my $run = $self->{+RUN} or return;
    $self->{+CONFIG}->orm->handle('runs')->where({run_id => $run->field('run_id')})->update($changes);
}

sub render_event {
    my $self = shift;
    my @args = @_;

    my $out;
    eval { $out = $self->_render_event(@args); 1 } and return $out;
    my $err = $@;
    warn "YathUI-DB Renderer error:\n====\n$err\n====\n";
    die $err unless $self->{+RUN};
}

sub _render_event {
    my $self = shift;
    my ($event) = @_;

    my $f = $event->{facet_data};

    if (my $runf = $f->{harness_run}) {
        my $run_id = $runf->{run_id} or die "No run-id?";

        my $orm = $self->{+CONFIG}->orm;

        my $p = $orm->find_or_insert(projects => {name     => $self->{+PROJECT}},              by => ['name']);
        my $u = $orm->find_or_insert(users    => {username => $self->{+USER}, role => 'user'}, by => ['username']);

        my $ydb = $self->settings->prefix('yathui-db') or die "No DB settings";
        my $run = $orm->insert(
            runs => {
                run_id     => $run_id,
                mode       => $self->settings->yathui->mode,
                buffer     => $ydb->buffering,
                status     => 'pending',
                user_id    => $u->field('user_id'),
                project_id => $p->field('project_id'),
            }
        );

        $self->{+RUN} = $run;

        my $processor = Test2::Harness::UI::RunProcessor->new(
            config   => $self->{+CONFIG},
            run      => $run,
            interval => $ydb->flush_interval,
        );

        $self->{+PROCESSOR} = $processor;
        $self->_started;
        $processor->start();
    }
    elsif (!$self->{+RUN}) {
        die "Run was not seen!";
    }

    $self->{+PROCESSOR}->process_event($event, $f);
}

sub finish {
    my $self = shift;

    delete $UNFINISHED{refaddr($self)};

    eval { $self->{+PROCESSOR}->finish(); 1 } or warn "YathUI-DB finish error:\n====\n$@\n====\n";

    $self->{+FINISHED} = 1;

    print $self->links;
}

sub _started {
    my $self = shift;

    $self->{+PID} = $$;
    $UNFINISHED{refaddr($self)} = $self;
}

sub _end_unfinished {
    my $self = shift;

    delete $UNFINISHED{refaddr($self)};

    # A forked child shares the run, but not the end of it.
    return unless $self->{+PID} == $$;

    # DBI's own END block may have closed every handle already, so this takes a new connection.
    local ($?, $@);
    my $ok = eval {
        $self->{+CONFIG}->orm->reconnect;
        $self->_update_run({status => 'broken', error => 'Run did not finish'});
        1;
    };
    my $err = $@;
    warn "YathUI-DB could not mark the unfinished run broken:\n$err" unless $ok;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::Renderer::UIDB - A yath renderer that writes the run into the UI database.

=head1 DESCRIPTION

Records the run, its jobs, and its events in the UI database while the tests
run, through L<Test2::Harness::UI::RunProcessor>. The UI shows the run live.
C<--yathui-db> and C<--yathui-only-db> add it (L<App::Yath::Plugin::YathUIDB>).

=head1 SYNOPSIS

=for highlighter language=bash

    yath test -pYathUIDB --yathui-db --yathui-db-dsn 'dbi:Pg:dbname=yathui' --yathui-project My-Dist

=head1 ATTRIBUTES AND METHODS

=over 4

=item $config = $renderer->config

Returns the L<Test2::Harness::UI::Config>, built from the yath settings
unless one was given to C<new()>.

=item $name = $renderer->project

=item $name = $renderer->user

Returns the project or user name the run is recorded under.

=item $run = $renderer->run

Returns the run row, or undef before the run starts.

=item $processor = $renderer->processor

Returns the L<Test2::Harness::UI::RunProcessor>, or undef before the run
starts.

=item $bool = $renderer->finished

Returns true once C<finish()> has been called.

=item $host = $renderer->host

Returns the hosts row for this machine, inserting it if needed.

=item $text = $renderer->links

Returns the text printed at the start and end of the run. It links to the
run if C<--yathui-url> is given, and is empty otherwise.

=item $renderer->render_event($event)

Records one event. Yath calls it for each event.

=item $renderer->step

Sends a resource snapshot if one is due. Yath calls it as the run goes.

=item $renderer->signal($signal)

Marks the run canceled.

=item $renderer->finish

Writes what is still buffered and prints the links.

=back

These read and send the resource snapshots of C<--yathui-resources>:

=over 4

=item $seconds = $renderer->resource_interval

Returns the seconds between snapshots, or undef if none are sent.

=item $state = $renderer->state

Returns the L<Test2::Harness::Runner::State> of the run, which lists the
resources.

=item $resources = $renderer->resources

Returns an arrayref of the resources that support snapshots.

=item $stamp = $renderer->last_resource_stamp

Returns the time of the last snapshot sent.

=item $stamp = $renderer->send_resources

Sends a snapshot if the interval has passed. Returns its time, or nothing if
none was sent. If sending fails it warns and goes on.

=back

=head1 NOTES

=over 4

=item 1.

C<new()> dies unless C<--yathui-project> and C<--yathui-user> are set, and
connects to the database at once, so a bad setting fails before the tests
run.

=item 2.

If yath exits after the run started but before C<finish()>, as it does when
an exception ends the run, the run is marked C<broken> as the program ends.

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
