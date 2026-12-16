package Test2::Harness::UI::Controller::Files;
use strict;
use warnings;

our $VERSION = '0.001000';

use Test2::Harness::UI::Response qw/resp error/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase;

my $FIELD_EXCLUSIONS = {
    -and => [
        {name => {'-not_in'   => [qw/coverage files_covered/]}},
        {name => {'-not_like' => 'time_%'}},
        {name => {'-not_like' => 'mem_%'}},
    ]
};

sub title { 'Files' }

sub handle {
    my $self = shift;
    my ($route) = @_;

    my $res = resp(200);
    $res->header('Cache-Control' => 'no-store');

    die error(404 => 'Missing route') unless $route;
    my $idx          = $route->{idx} //= 0;
    my $json         = $route->{json};
    my $project_name = $route->{project};
    my $source       = $route->{source};
    my $username     = $route->{username};
    my $failed       = $route->{failed};

    die error(404 => 'No source') unless $source || $project_name;
    my $orm = $self->orm;

    my $run = $self->_find_run(
        username     => $username,
        project_name => $project_name,
        source       => $source,
        idx          => $idx,
    );

    my $search = {'jobs.run_id' => $run->field('run_id'), 'jobs.retry' => 0};
    $search->{'jobs.fail'} = 1 if $failed;

    my @files = map { [$_->row('jobs'), $_->row('test_files')] } $orm->handle('jobs')->left_join('test_files')->where($search)->order_by('test_files.filename')->fields([qw/jobs.job_id jobs.fail test_files.filename/])->all;

    unless ($json) {
        $res->content_type('text/plain');
        my $body = join "\n" => map { $_->[1] ? $_->[1]->field('filename') : '' } @files;
        $res->body("$body\n");
        return $res;
    }

    $res->content_type('application/json');
    $res->raw_body($self->_json_data($run, \@files));
    return $res;
}

sub failed_subtests {
    my $self = shift;
    my ($job) = @_;

    my $subtests = {};

    for my $event ($job->follow_fk('events')->and({nested => 0, is_subtest => 1})->all) {
        my $f = $event->field('facets');
        next unless $f->{assert};
        next if $f->{assert}->{pass};

        if ($f->{parent}) {
            my $name = $f->{parent}->{details} || $f->{assert}->{details} || $f->{about}->{details} || 'unnamed subtest';
            $subtests->{$name}++;
        }
        else {
            $subtests->{'~'}++;
        }
    }

    return [sort keys %$subtests];
}

sub _find_run {
    my $self = shift;
    my (%params) = @_;

    my $run;
    my $ok = eval {
        $run = $self->orm->vague_run_search(%params, legacy_uuid_lookup => $self->{+CONFIG}->legacy_uuid_lookup);
        1;
    };
    my $err = $@;
    die error(400 => "Invalid Request: $err") unless $ok;
    die error(404 => 'No Data')               unless $run;

    return $run;
}

sub _json_data {
    my $self = shift;
    my ($run, $files) = @_;

    my $req     = $self->{+REQUEST};
    my $orm     = $self->orm;
    my $run_id  = $run->field('run_id');
    my $run_uri = $req->base . "view/$run_id";

    my $data = {
        last_run_stamp => $run->utc_datetime('added')->epoch,
        run_id         => $run_id,
        run_uri        => $run_uri,
        fields         => [$run->follow_fk('run_fields')->and($FIELD_EXCLUSIONS)->order_by([qw/name run_field_id/])->all],
        failures       => [],
        passes         => [],
    };

    my $failures = $data->{failures};
    my $passes   = $data->{passes};

    # One query for the fields of every job, grouped per job, by name with the id breaking ties.
    my %job_fields;
    if (@$files) {
        my @job_keys = map { $_->[0]->field('job_key') } @$files;
        push @{$job_fields{$_->field('job_key')}} => $_ for $orm->handle('job_fields')->where({job_key => {-in => \@job_keys}})->and($FIELD_EXCLUSIONS)->order_by([qw/name job_field_id/])->all;
    }

    for my $set (@$files) {
        my ($job, $test_file) = @$set;
        my $job_key = $job->field('job_key');

        my $row = {
            file    => $test_file ? $test_file->field('filename') : undef,
            fields  => $job_fields{$job_key} // [],
            job_id  => $job->field('job_id'),
            job_key => $job_key,
            uri     => "$run_uri/$job_key",
        };

        if ($job->field('fail')) {
            $row->{subtests} = $self->failed_subtests($job);
            push @$failures => $row;
        }
        else {
            push @$passes => $row;
        }
    }

    return $data;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Files - Lists the test files of a run.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. Finds the latest complete run that matches the
route (see C<vague_run_search()> in L<Test2::Harness::UI::ORM>) and lists its
test files. The C</failed> routes list only the files that failed.

=over 4

=item C</files/:source>

=item C</failed/:source>

Returns the file names as plain text, one per line. C<:source> is a run,
project, or user, by id or name.

=item C</files/:source/json>

=item C</files/:project/:idx>

=item C</files/:project/:username/:idx>

The same C</failed> forms exist. Each returns JSON with the run id, its link,
and its fields, and the passing and failing files with their fields. Failing
files include their failed subtests. C<:idx> skips that many newer runs.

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
