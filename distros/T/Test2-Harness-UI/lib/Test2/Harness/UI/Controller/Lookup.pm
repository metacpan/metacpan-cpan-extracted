package Test2::Harness::UI::Controller::Lookup;
use strict;
use warnings;

our $VERSION = '0.001001';

use Test2::Harness::Util qw/looks_like_uuid/;
use Test2::Harness::UI::UUID qw/uuid_lookup/;
use Test2::Harness::UI::Response qw/resp error/;
use Test2::Harness::UI::Util qw/share_dir/;
use Test2::Harness::Util::JSON qw/encode_json/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase qw/<title/;

sub handle {
    my $self = shift;
    my ($route) = @_;

    $self->{+TITLE} = 'YathUI';

    my $req = $self->{+REQUEST};

    my $lookup = $route->{lookup} // $req->param('lookup') or die error(404 => 'Nothing to lookup');
    return $self->data($lookup) if $route->{data};

    my $res = resp(200);
    $res->add_css('view.css');
    $res->add_js('runtable.js');
    $res->add_js('jobtable.js');
    $res->add_js('eventtable.js');
    $res->add_js('lookup.js');

    my $tx = Text::Xslate->new(path => [share_dir('templates')]);

    my $base_uri = $req->base->as_string;
    my $data_uri = join '/' => $base_uri . 'lookup', 'data', $lookup;

    my $content = $tx->render(
        'lookup.tx',
        {
            base_uri => $req->base->as_string,
            user     => $req->user,
            data_uri => $data_uri,
        }
    );

    $res->raw_body($content);
    return $res;
}

sub data {
    my $self = shift;
    my ($lookup) = @_;

    my $req = $self->{+REQUEST};
    my $res = resp(200);

    my @sources = qw/run jobs event/;

    my @out;

    $res->stream(
        content_type => 'application/x-jsonl; charset=utf-8',

        done => sub {
            return 0 if @out;
            return 0 if @sources;
            return 1;
        },

        fetch => sub {
            return shift @out if @out;

            return unless @sources;
            my $source = shift @sources;
            my $meth   = "lookup_$source";
            push @out => $self->$meth($lookup, {});

            return shift @out;
        },
    );

    return $res;
}

sub lookup_run {
    my $self = shift;
    my ($lookup, $state) = @_;

    return unless $lookup;
    return if $state->{run}->{$lookup}++;

    my $run = $self->find_uuid(runs => $lookup) or return ();

    return (
        encode_json({type => 'run', data => $run}) . "\n",
    );
}

sub lookup_jobs {
    my $self = shift;
    my ($lookup, $state) = @_;

    return unless $lookup && looks_like_uuid($lookup);
    return if $state->{job}->{$lookup}++;

    my $orm    = $self->orm;
    my $legacy = $self->{+CONFIG}->legacy_uuid_lookup;

    my @out;

    for my $key (qw/job_id job_key/) {
        my $jobs = uuid_lookup($lookup, $legacy, sub { my @jobs = $orm->handle('jobs')->where({$key => $_[0]})->all; @jobs ? \@jobs : undef }) or next;

        for my $job (@$jobs) {
            push @out => $self->lookup_run($job->field('run_id'), $state);
            push @out => encode_json({type => 'job', data => $job->glance_data}) . "\n";
        }
    }

    return @out;
}

sub lookup_event {
    my $self = shift;
    my ($lookup, $state) = @_;

    return unless $lookup;
    return if $state->{event}->{$lookup}++;

    my $event = $self->find_uuid(events => $lookup) or return ();

    return (
        $self->lookup_jobs($event->field('job_key'), $state),
        encode_json({type => 'event', data => $event->line_data}) . "\n"
    );
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Lookup - Finds the runs, jobs, and events with an id.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. Takes an id from the route or the C<lookup>
query parameter and finds the run, the jobs (by job id or job key), and the
event it names, with the run and job each belongs to.

=over 4

=item C</lookup>

=item C</lookup/:lookup>

Returns the HTML page.

=item C</lookup/data/:lookup>

Streams what it found as JSON lines, for the page.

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
