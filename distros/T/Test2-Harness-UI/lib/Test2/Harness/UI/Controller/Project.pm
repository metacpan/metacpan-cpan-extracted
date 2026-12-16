package Test2::Harness::UI::Controller::Project;
use strict;
use warnings;

our $VERSION = '0.001000';

use Time::Elapsed qw/elapsed/;
use List::Util qw/sum/;
use Text::Xslate();
use DBIx::QuickORM::Value qw/sql/;
use Test2::Harness::Util qw/looks_like_uuid/;
use Test2::Harness::UI::Util qw/share_dir shown_error is_tz_offset day_start/;
use Test2::Harness::UI::Response qw/resp error/;
use Test2::Harness::Util::JSON qw/encode_json decode_json/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase;

sub display_duration {
    my $self = shift;
    my $dur  = shift // return "N/A";
    return elapsed($dur) || sprintf('%1.1f seconds', $dur);
}

sub title { 'Project Stats' }

sub users {
    my $self = shift;
    my ($project) = @_;

    my @rows = $self->orm->handle('users')->join('runs')->where({'runs.project_id' => $project->field('project_id')})->group_by('users.user_id', 'users.username')->fields({user_id => 'users.user_id', username => 'users.username'})->all;

    my $owner = $project->field('owner');
    my @out;
    for my $row (@rows) {
        my ($user_id, $username) = $row->fields(qw/user_id username/);
        my $is_owner = ($owner && $user_id eq $owner) ? 1 : 0;
        push @out => {user_id => $user_id, username => $username, owner => $is_owner};
    }

    @out = sort { $b->{owner} cmp $a->{owner} || $a->{username} cmp $b->{username} } @out;

    return \@out;
}

sub handle {
    my $self = shift;
    my ($route) = @_;

    my $req = $self->request;
    my $it  = $route->{id} or die error(404 => 'No id');

    my $n     = $route->{n}     // 25;
    my $stats = $route->{stats} // 0;

    my $project = $self->orm->handle('projects')->where({name => $it})->first || $self->find_uuid(projects => $it);
    die error(404 => 'Invalid Project') unless $project;

    return $self->html($req, $project, $n)
        unless $stats;

    return $self->stats($req, $project);
}

sub html {
    my $self = shift;
    my ($req, $project, $n) = @_;

    my $tx = Text::Xslate->new(path => [share_dir('templates')]);

    my $res = resp(200);
    $res->add_css('view.css');
    $res->add_css('project.css');
    $res->add_js('runtable.js');
    $res->add_js('project.js');
    $res->add_js('chart.min.js');

    my $content = $tx->render(
        'project.tx',
        {
            project  => $project->TO_JSON,
            base_uri => $req->base->as_string,
            n        => $n,
            users    => $self->users($project),
        }
    );

    $res->raw_body($content);
    return $res;
}

sub stats {
    my $self = shift;
    my ($req, $project, $n) = @_;

    my $json  = $req->content;
    my $stats = decode_json($json);

    my $res = resp(200);

    $res->stream(
        content_type => 'application/x-jsonl; charset=utf-8',
        cache        => 0,

        done => sub {
            return 0 if @$stats;
            return 1;
        },

        fetch => sub {
            my $s    = shift(@$stats) or return;
            my $data = $self->build_stat($project => $s);
            return encode_json($data) . "\n";
        },
    );

    return $res;
}

my %VALID_TYPES = (
    run_list           => 1,
    coverage           => 1,
    uncovered          => 1,
    user_summary       => 1,
    expensive_users    => 1,
    expensive_files    => 1,
    expensive_subtests => 1,
);

sub build_stat {
    my $self = shift;
    my ($project, $stat) = @_;

    return unless $stat;

    my $type = $stat->{type};

    return {%$stat, error => "Invalid type '$type'"} unless $VALID_TYPES{$type};

    # The users reach where() as values, so they must be plain user ids and never structures.
    my $users = $stat->{users} //= [];
    return {%$stat, error => "'users' must be a list of user ids"} unless ref($users) eq 'ARRAY' && !grep { ref($_) || !looks_like_uuid($_) } @$users;

    my $tz = $stat->{tz_offset};
    return {%$stat, error => "'tz_offset' must be whole minutes from -1440 to 1440"} unless !defined($tz) || is_tz_offset($tz);

    eval {
        my $meth = "_build_stat_$type";
        $self->$meth($project => $stat);
        1;
    } or return {%$stat, error => shown_error($self->config, $@, keep_message => 1)};

    return $stat;
}

# Returns the start of the day as UTC. $offset is the viewer's zone in minutes behind UTC, as Date.getTimezoneOffset() returns it.
sub parse_date {
    my $self = shift;
    my ($raw, $offset) = @_;

    my ($m, $d, $y) = split '/', $raw;
    return day_start($y, $m, $d, $offset);
}

# Returns the extra conditions on reporting rows that the stat's n, users, and dates ask for.
sub get_add_query {
    my $self = shift;
    my ($project, $stat, %overrides) = @_;

    my $n     = $overrides{n}          // $stat->{n};
    my $users = $overrides{users}      // $stat->{users};
    my $start = $overrides{start_date} // $stat->{start_date};
    my $end   = $overrides{end_date}   // $stat->{end_date};

    my $range = $start && $end;

    return {} unless $n || @$users || $range;

    my $orm        = $self->orm;
    my $project_id = $project->field('project_id');

    my %add;
    $add{'reporting.user_id'} = {-in => [@$users]} if @$users;

    return \%add unless $n || $range;

    # The window is a set of runs, and reporting rows match by run_id. Their run_ord can differ from the run's, as
    # when an older Sync copied another database's.
    my %runs = (project_id => $project_id);

    if ($range) {
        # The end date is a whole day, so stop before the day after it. Days start at midnight in the viewer's zone.
        $start = $self->parse_date($start, $stat->{tz_offset});
        $end   = $self->parse_date($end,   $stat->{tz_offset})->add(days => 1);

        $runs{added} = {'>=' => $start, '<' => $end};
    }
    else {
        # The oldest of the last $n runs, by these users when given. With fewer runs than that, every run counts.
        $runs{user_id} = {-in => [@$users]} if @$users;
        my $oldest = $orm->handle('runs')->where(\%runs)->fields(['run_ord'])->order_by({-desc => 'run_ord'})->offset($n - 1)->one or return \%add;
        $runs{run_ord} = {'>=' => $oldest->field('run_ord')};
    }

    $add{'reporting.run_id'} = {-in => $orm->handle('runs')->where(\%runs)->fields(['run_id'])};
    return \%add;
}

sub _build_stat_run_list {
    my $self = shift;
    my ($project, $stat) = @_;

    my $orm = $self->orm;
    my $add = $self->get_add_query($project, $stat);

    my @ids = map { $_->field('run_id') } $orm->handle('reporting')->where({'reporting.project_id' => $project->field('project_id'), %$add})->group_by('run_id')->all;

    my @runs = $orm->handle('runs')->where({run_id => {-in => \@ids}})->order_by({-desc => 'run_ord'})->all;

    $stat->{runs} = Test2::Harness::UI::ORM::Table::Run->batch_json(\@runs);
}

# Speed matters here: these aggregate the large reporting table, so keep each query one GROUP BY over reporting.
sub _reporting_stats {
    my $self = shift;
    my ($project, $stat, %params) = @_;

    my $add = $self->get_add_query($project, $stat);

    my $h = $self->orm->handle('reporting');
    $h = $h->left_join($params{join}) if $params{join};

    $h = $h->where({'reporting.project_id' => $project->field('project_id'), %{$params{where}}, %$add})->group_by(@{$params{group_by}})->fields($params{fields});
    $h = $h->order_by($params{order_by}) if $params{order_by};

    return $h->data_only->all;
}

sub _build_stat_expensive_files {
    my $self = shift;
    my ($project, $stat) = @_;

    my @cols = qw/filename total_duration average_duration runs tries users pass fail retry abort/;
    my @data = $self->_reporting_stats(
        $project, $stat,
        join     => 'test_files',
        where    => {'reporting.subtest' => undef, 'reporting.test_file_id' => {'!=' => undef}},
        group_by => ['test_files.filename'],
        fields   => {
            filename         => 'test_files.filename',
            total_duration   => sql('SUM(reporting.duration)'),
            average_duration => sql('AVG(reporting.duration)'),
            runs             => sql('COUNT(DISTINCT(reporting.run_id))'),
            tries            => sql('COUNT(reporting.duration)'),
            users            => sql('COUNT(DISTINCT(reporting.user_id))'),
            pass             => sql('SUM(reporting.pass)'),
            fail             => sql('SUM(reporting.fail)'),
            retry            => sql('SUM(reporting.retry)'),
            abort            => sql('SUM(reporting.abort)'),
        },
    );

    my @rows;
    for my $row (sort { $b->[1] <=> $a->[1] } map { [@{$_}{@cols}] } @data) {
        splice(
            @$row, 6, 0,
            int($row->[6] / $row->[4] * 100) . '%',
            int($row->[7] / $row->[4] * 100) . '%',
        );
        $row->[1] = {formatted => $self->display_duration($row->[1]), raw => $row->[1]};
        $row->[2] = {formatted => $self->display_duration($row->[2]), raw => $row->[2]};
        unshift @$row => {};
        push @rows => $row;
    }

    $stat->{table} = {
        class    => 'expense',
        sortable => 1,
        header   => ['Test File', 'Total Time', 'Average Time', 'Runs', 'Jobs', 'Users', 'Pass Rate', 'Failure Rate', 'Passes', 'Fails', 'Retries', 'Aborts'],
        rows     => \@rows,
    };
}

sub _build_stat_expensive_subtests {
    my $self = shift;
    my ($project, $stat) = @_;

    my @cols = qw/filename subtest total_duration average_duration runs tries users pass fail abort/;
    my @data = $self->_reporting_stats(
        $project, $stat,
        join     => 'test_files',
        where    => {'reporting.subtest' => {'!=' => undef}, 'reporting.test_file_id' => {'!=' => undef}},
        group_by => ['test_files.filename', 'reporting.subtest'],
        fields   => {
            filename         => 'test_files.filename',
            subtest          => 'reporting.subtest',
            total_duration   => sql('SUM(reporting.duration)'),
            average_duration => sql('AVG(reporting.duration)'),
            runs             => sql('COUNT(DISTINCT(reporting.run_id))'),
            tries            => sql('COUNT(reporting.duration)'),
            users            => sql('COUNT(DISTINCT(reporting.user_id))'),
            pass             => sql('SUM(reporting.pass)'),
            fail             => sql('SUM(reporting.fail)'),
            abort            => sql('SUM(reporting.abort)'),
        },
    );

    my @rows;
    for my $row (sort { $b->[2] <=> $a->[2] } map { [@{$_}{@cols}] } @data) {
        splice(
            @$row, 7, 0,
            int($row->[7] / $row->[5] * 100) . '%',
            int($row->[8] / $row->[5] * 100) . '%',
        );
        $row->[2] = {formatted => $self->display_duration($row->[2]), raw => $row->[2]};
        $row->[3] = {formatted => $self->display_duration($row->[3]), raw => $row->[3]};
        unshift @$row => {};
        push @rows => $row;
    }

    $stat->{table} = {
        class    => 'expense',
        sortable => 1,
        header   => ['Test File', 'Subtest', 'Total Time', 'Average Time', 'Runs', 'Jobs', 'Users', 'Pass Rate', 'Failure Rate', 'Passes', 'Fails', 'Aborts'],
        rows     => \@rows,
    };
}

sub _build_stat_expensive_users {
    my $self = shift;
    my ($project, $stat) = @_;

    my @cols = qw/username total_duration average_duration runs pass fail abort/;
    my @data = $self->_reporting_stats(
        $project, $stat,
        join     => 'users',
        where    => {'reporting.job_key' => undef, 'reporting.subtest' => undef},
        group_by => ['users.username'],
        fields   => {
            username         => 'users.username',
            total_duration   => sql('SUM(reporting.duration)'),
            average_duration => sql('AVG(reporting.duration)'),
            runs             => sql('COUNT(reporting.duration)'),
            pass             => sql('SUM(reporting.pass)'),
            fail             => sql('SUM(reporting.fail)'),
            abort            => sql('SUM(reporting.abort)'),
        },
    );

    my @rows;
    for my $row (sort { $b->[1] <=> $a->[1] } map { [@{$_}{@cols}] } @data) {
        splice(
            @$row, 4, 0,
            int($row->[4] / $row->[3] * 100) . '%',
            int($row->[5] / $row->[3] * 100) . '%',
        );
        $row->[1] = {formatted => $self->display_duration($row->[1]), raw => $row->[1]};
        $row->[2] = {formatted => $self->display_duration($row->[2]), raw => $row->[2]};
        unshift @$row => {};
        push @rows => $row;
    }

    $stat->{table} = {
        class    => 'expense',
        sortable => 1,
        header   => ['User', 'Total Time', 'Average Time', 'Runs', 'Pass Rate', 'Fail Rate', 'Passes', 'Fails', 'Aborts'],
        rows     => \@rows,
    };
}

sub _build_stat_user_summary {
    my $self = shift;
    my ($project, $stat) = @_;

    my @data = $self->_reporting_stats(
        $project, $stat,
        where    => {},
        group_by => ['has_file', 'has_subtest'],
        fields   => {
            total_duration    => sql('SUM(duration)'),
            average_duration  => sql('AVG(duration)'),
            runs              => sql('COUNT(DISTINCT(run_id))'),
            users             => sql('COUNT(DISTINCT(user_id))'),
            pass              => sql('SUM(pass)'),
            fail              => sql('SUM(fail)'),
            retry             => sql('SUM(retry)'),
            abort             => sql('SUM(abort)'),
            has_file          => sql('CASE WHEN test_file_id IS NULL THEN FALSE ELSE TRUE END'),
            has_subtest       => sql('CASE WHEN subtest      IS NULL THEN FALSE ELSE TRUE END'),
            total_subtests    => sql('COUNT(subtest)'),
            total_test_files  => sql('COUNT(test_file_id)'),
            unique_subtests   => sql('COUNT(DISTINCT(subtest))'),
            unique_test_files => sql('COUNT(DISTINCT(test_file_id))'),
        },
    );

    # Run rows have neither a file nor a subtest, job rows have a file, and subtest rows have both.
    my %groups = map { (($_->{has_file} ? 'file' : 'none') . ($_->{has_subtest} ? '+subtest' : '') => $_) } @data;

    my $runs = $groups{none} // {};

    return $stat->{text} = "No run data." unless $runs->{runs};

    my $jobs = $groups{file}           // {};
    my $subs = $groups{'file+subtest'} // {};

    $stat->{pair_sets} = [];

    push @{$stat->{pair_sets}} => [
        ['User Summary'],
        ["Total unique users"    => $runs->{users} // 0],
        ["Average time per user" => $self->display_duration(($runs->{total_duration} // 0) / $runs->{users})],
        ["Average runs per user" => $runs->{runs} / $runs->{users}],
    ] if $runs->{runs} && $runs->{users};

    push @{$stat->{pair_sets}} => [
        ['Run Summary'],
        ["Total time spent running tests" => $self->display_duration($runs->{total_duration}   // 0)],
        ["Average time per test run"      => $self->display_duration($runs->{average_duration} // 0)],
        ["Total runs"            => $runs->{runs}  // 0],
        ["Total incomplete runs" => $runs->{abort} // 0],
        ["Total passed runs"     => $runs->{pass}  // 0],
        ["Total failed runs"     => $runs->{fail}  // 0],
    ] if $runs->{runs};

    push @{$stat->{pair_sets}} => [
        ['Job Summary'],
        ["Average time per job"    => $self->display_duration($jobs->{total_duration} / $jobs->{total_test_files})],
        ["Total unique test files" => $jobs->{unique_test_files} // 0],
        ["Total jobs executed"     => $jobs->{total_test_files}  // 0],
        ["Total passed files"      => $jobs->{pass}              // 0],
        ["Total failed files"      => $jobs->{fail}              // 0],
        ["Total retried files"     => $jobs->{retry}             // 0],
    ] if $jobs->{total_test_files};

    push @{$stat->{pair_sets}} => [
        ['Subtest Summary'],
        ["Average time per subtest" => $self->display_duration($subs->{total_duration} / $subs->{total_subtests})],
        ["Total unique subtests"    => $subs->{unique_subtests} // 0],
        ["Total subtests executed"  => $subs->{total_subtests}  // 0],
        ["Total passed subtests"    => $subs->{pass}            // 0],
        ["Total failed sustests"    => $subs->{fail}            // 0],
        ["Total retried subtests"   => $subs->{retry}           // 0],
    ] if $subs->{total_subtests};
}

sub _build_stat_uncovered {
    my $self = shift;
    my ($project, $stat) = @_;

    my $pair = $self->_coverage_fields($project, $stat)->one;

    return $stat->{text} = "No coverage data."
        unless $pair;

    my $untested = $pair->row('run_fields')->field('data')->{untested};
    my $files    = $untested->{files} // [];
    my $subs     = $untested->{subs}  // {};

    my $data = {};
    for my $file (sort @$files, keys %$subs) {
        $data->{$file} //= $subs->{$file} // [];
    }

    return $stat->{text} = "Full Coverage!"
        unless keys %$data;

    $stat->{json} = $data;
}

sub _build_stat_coverage {
    my $self = shift;
    my ($project, $stat) = @_;

    my $n = $stat->{n};

    my $h = $self->_coverage_fields($project, $stat);
    $h = $h->limit($n) if $n;
    my @items = reverse map { $_->row('run_fields') } $h->all;

    my $labels = [];
    my $subs   = [];
    my $files  = [];
    for my $item (@items) {
        my $data = $item->field('data') or next;
        push @$labels => '';
        my $metrics = $data->{metrics} // $data;
        push @$files => int($metrics->{files}->{tested} / $metrics->{files}->{total} * 100) if $metrics->{files}->{total};
        push @$subs  => int($metrics->{subs}->{tested} / $metrics->{subs}->{total} * 100)   if $metrics->{subs}->{total};
    }

    return $stat->{text} = "No sub or file data."
        unless @$files || @$subs;

    $stat->{chart} = {
        type => 'line',
        data => {
            labels   => $labels,
            datasets => [
                {
                    label           => 'Subroutine Coverage',
                    data            => $subs,
                    borderColor     => 'rgb(50, 255, 50)',
                    backgroundColor => 'rgb(50, 255, 50)',
                },
                {
                    label           => 'File Coverage',
                    data            => $files,
                    borderColor     => 'rgb(50, 50, 255)',
                    backgroundColor => 'rgb(50, 50, 255)',
                }
            ],
        },
        options => {
            elements => {
                point => {radius      => 3},
                line  => {borderWidth => 1},
            },
            scales => {
                y => {
                    beginAtZero => \1,
                    ticks       => {
                        callback => 'percent',
                    },
                },
            },
        },
    };
}

sub _coverage_fields {
    my $self = shift;
    my ($project, $stat) = @_;

    my $users = $stat->{users};

    return $self->orm->handle('run_fields')->join('runs')->where({
        'run_fields.name'   => 'coverage',
        'run_fields.data'   => {'!=' => undef},
        'runs.project_id'   => $project->field('project_id'),
        'runs.has_coverage' => 1,
        @$users ? ('runs.user_id' => {-in => [@$users]}) : (),
    })->order_by({-desc => 'runs.added'});
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Project - The project statistics page.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. C<:id> is a project name or id.

=over 4

=item C</project/:id>

=item C</project/:id/:n>

Returns the HTML page, for the latest C<:n> runs. C<:n> defaults to 25.

=item C</project/:id/stats>

Takes a JSON list of the statistics to build in the request body, and
streams each result as a JSON line. The statistics are C<run_list>,
C<coverage>, C<uncovered>, C<user_summary>, C<expensive_users>,
C<expensive_files>, and C<expensive_subtests>.

=for highlighter language=json

    [{"type": "run_list", "start_date": "12/01/2026", "end_date": "12/03/2026", "tz_offset": 480}]

A date range covers whole days, the end date included. C<tz_offset> is the
viewer's zone in minutes behind UTC, the value C<Date.getTimezoneOffset()>
returns in JavaScript (480 for UTC-8). Days start at midnight in that zone,
or in UTC without it.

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
