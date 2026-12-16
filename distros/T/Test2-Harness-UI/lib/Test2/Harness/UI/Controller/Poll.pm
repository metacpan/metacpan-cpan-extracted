package Test2::Harness::UI::Controller::Poll;
use strict;
use warnings;

our $VERSION = '0.001000';

use Digest::MD5 qw/md5_hex/;
use Test2::Harness::Util qw/looks_like_uuid/;
use Test2::Harness::UI::Response qw/resp error/;
use Test2::Harness::UI::Util qw/is_tz_offset day_start/;
use Test2::Harness::Util::JSON qw/decode_json encode_canon_json/;

use Test2::Harness::UI::ORM::Table::Event;
use Test2::Harness::UI::ORM::Table::Job;
use Test2::Harness::UI::ORM::Table::Run;
use Test2::Harness::UI::Controller::Filter;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase;

use constant PAGE_SIZE     => 25;
use constant MAX_PAGE_SIZE => 250;
use constant NEW_RUN_LIMIT => 100;
use constant EVENT_LIMIT   => 1000;
use constant JOB_LIMIT     => 500;

# A run's sys or git field can arrive after the run, so a list filtered on them checks its newest runs again on each
# poll: as many as its page holds, up to this many.
use constant RECHECK_RUNS => 50;

# stdout, stderr, and parameters can be large, and the job list never shows them.
my @JOB_FIELDS = qw{
    job_key job_id job_try job_ord run_id is_harness_out status test_file_id name fail retry exit_code
    launch start ended duration pass_count fail_count
};

sub title { 'Poll' }

sub handle {
    my $self = shift;
    my ($route) = @_;

    my $req  = $self->{+REQUEST};
    my $args = $self->_args($req);

    my %out;
    my ($run, $job) = $self->_poll_runs($route, $args, \%out);

    $self->_poll_jobs($run, $args->{job}, \%out, $job) if $run && !$route->{run_only};
    $self->_poll_events($job, $args->{event}, \%out)   if $job;

    # A job left unfinished in a complete run (canceled or broken) never changes again.
    $out{unfinished} = (grep { %{$_->{track} // {}} } values %out) ? 1 : 0;
    $out{unfinished} = 1 if $job && !$job->complete && !$run->complete;

    my $res = resp(200);
    $res->header('Cache-Control' => 'no-store');
    $res->content_type('application/json');
    $res->raw_body(\%out);
    return $res;
}

# The cursors come as a JSON body. A page of older or newer runs is named in the query string.
sub _args {
    my $self = shift;
    my ($req) = @_;

    my $body = $req->content;
    my $args;
    if (defined($body) && length($body)) {
        my $ok = eval { $args = decode_json($body); 1 };
        die error(400 => 'The body must be a JSON object') unless $ok && ref($args) eq 'HASH';
    }
    $args //= {};

    for my $kind (qw/run job event/) {
        my $set = $args->{$kind} // next;
        die error(400 => "'$kind' must be an object")             unless ref($set) eq 'HASH';
        die error(400 => "'$kind.since' must be a whole number")  unless !defined($set->{since})  || $self->_is_ord($set->{since});
        die error(400 => "'$kind.offset' must be a whole number") unless !defined($set->{offset}) || $self->_is_ord($set->{offset});
        die error(400 => "'$kind.track' must map ids to signatures") if defined($set->{track}) && ref($set->{track}) ne 'HASH';
    }

    my $p = $req->parameters;
    for my $name (qw/before after count/) {
        my $val = $p->{$name} // next;
        die error(400 => "'$name' must be a positive whole number") unless $val =~ m/^[1-9]/ && $self->_is_ord($val);
        $args->{run}->{$name} = $val;
    }
    die error(400 => "Give 'before' or 'after', not both") if defined($p->{before}) && defined($p->{after});

    $args->{filter} = $self->_filter_args($p);

    return $args;
}

# The run list filters in the query string. Dates become the UTC start of the first day and of the day after the last.
sub _filter_args {
    my $self = shift;
    my ($p) = @_;

    my $class = 'Test2::Harness::UI::Controller::Filter';
    my $max   = $class->MAX_LENGTH;

    my %filter;
    for my $kind ($class->KINDS) {
        my @vals = $p->get_all($kind) or next;
        die error(400 => "'$kind' must be 1 to $max characters") if grep { !length($_) || length($_) > $max } @vals;
        $filter{$kind} = \@vals;
    }

    for my $kind (sort keys %{$class->RUN_FIELDS}) {
        my $match = $p->{"${kind}_match"} // next;
        die error(400 => "'${kind}_match' must be one of " . join(', ' => $class->MATCHES)) unless grep { $_ eq $match } $class->MATCHES;
        $filter{match}->{$kind} = $match                                                    unless $match eq 'exact';
    }

    if (defined(my $pinned = $p->{pinned})) {
        die error(400 => "'pinned' must be 'yes' or 'no'") unless $pinned eq 'yes' || $pinned eq 'no';
        $filter{pinned} = $pinned eq 'yes' ? 1 : 0;
    }

    my $tz = $p->{tz_offset};
    die error(400 => "'tz_offset' must be whole minutes from -1440 to 1440") if defined($tz) && !is_tz_offset($tz);

    for my $name (qw/from to/) {
        my $val = $p->{$name} // next;
        my @ymd = $val =~ m/\A(\d{4})-(\d\d)-(\d\d)\z/;
        # Bounds outside 4-digit years compare wrongly as text on SQLite, and MySQL dates start at year 1000.
        my $day = @ymd && $ymd[0] >= 1000 && $ymd[0] < 9999 ? eval { day_start(@ymd, $tz) } : undef;
        die error(400 => "'$name' must be a date as YYYY-MM-DD") unless $day;
        $filter{$name} = $name eq 'to' ? $day->add(days => 1) : $day;
    }

    return \%filter;
}

# A whole number that fits a bigint column.
sub _is_ord {
    my $self = shift;
    my ($val) = @_;
    return 0 if ref($val) || $val !~ m/^\d+$/;
    $val =~ s/^0+(?=\d)//;
    return length($val) < 19 || (length($val) == 19 && $val le '9223372036854775807');
}

# Returns the run and job of a run or job view, nothing for a list of runs.
sub _poll_runs {
    my $self = shift;
    my ($route, $args, $out) = @_;

    my $orm    = $self->orm;
    my $id     = $route->{id};
    my $run_id = $route->{run_id};
    my %scope;

    if ($id) {
        if (my $project = $orm->handle('projects')->where({name => $id})->first || $self->find_uuid(projects => $id)) {
            $scope{project_id} = $project->field('project_id');
        }
        elsif (my $user = $orm->handle('users')->where({username => $id})->first || $self->find_uuid(users => $id)) {
            $scope{user_id} = $user->field('user_id');
        }
        else {
            $run_id //= $id;
        }
    }

    unless ($run_id) {
        my $filter  = $args->{filter};
        my @filters = $self->_filter_where($filter);
        $scope{-and} = \@filters if @filters;
        my $recheck = grep { $filter->{$_} } keys %{Test2::Harness::UI::Controller::Filter->RUN_FIELDS};
        $out->{run} = $self->_run_list(\%scope, $args->{run} // {}, $recheck);
        return;
    }

    die error(404 => 'Invalid run id') unless looks_like_uuid($run_id);
    my $run = $self->find_uuid(runs => $run_id) or die error(404 => 'Invalid run');
    $out->{run} = $self->_changes(run => {run_id => $run->field('run_id')}, $args->{run} // {});

    my $job_uuid = $route->{job} // return ($run);
    die error(404 => 'Invalid job id') unless looks_like_uuid($job_uuid);
    my $job = $self->find_job($job_uuid, $route->{try}) or die error(404 => 'Invalid job');

    return ($run, $job);
}

# A page of runs, newest first. Without 'since' it is the newest page, or with 'before' or 'after' the page just
# older or newer than that run_ord. An 'after' page that would reach the newest run is the newest page.
sub _run_list {
    my $self = shift;
    my ($scope, $set, $recheck) = @_;

    my $count = $set->{count} // PAGE_SIZE;
    $count = MAX_PAGE_SIZE if $count > MAX_PAGE_SIZE;

    # A recheck deeper than the page would send runs below it as changed, and the browser would add them.
    my $depth = !$recheck ? 0 : $count < RECHECK_RUNS ? $count : RECHECK_RUNS;

    return $self->_changes(run => $scope, $set, $depth) if defined $set->{since};

    my $before = $set->{before};
    my $runs   = $set->{after} ? $self->_runs_after($scope, $set->{after}, $count) : undef;

    my $newer = 1;
    unless ($runs) {
        $runs  = [$self->_runs({%$scope, $before ? (run_ord => {'<' => $before}) : ()})->limit($count)->all];
        $newer = $before ? $self->_has_run({%$scope, run_ord => {'>=' => $before}}) : 0;
    }

    my $last = @$runs < $depth   ? $#$runs                                                  : $depth - 1;
    my %keep = $depth && !$newer ? map { ($self->_id(run => $runs->[$_]) => 1) } 0 .. $last : ();
    my $out  = $self->_render_set(run => $runs, [], {}, \%keep);
    $out->{more}  = @$runs ? $self->_has_run({%$scope, run_ord => {'<' => $runs->[-1]->field('run_ord')}}) : 0;
    $out->{newer} = $newer;
    return $out;
}

# The runs just newer than run_ord $after, newest first. Returns undef if they all fit on the newest page.
sub _runs_after {
    my $self = shift;
    my ($scope, $after, $count) = @_;

    my @runs = $self->_runs({%$scope, run_ord => {'>' => $after}}, {-asc => 'run_ord'})->limit($count + 1)->all;
    return undef unless @runs > $count;

    pop @runs;
    return [reverse @runs];
}

# The conditions the filters put on the run list. Each is its own item of an -and list, so none replaces another or a
# condition of the page.
sub _filter_where {
    my $self = shift;
    my ($filter) = @_;

    my $orm = $self->orm;
    my @and;

    push @and => {user_id    => {-in => $orm->handle('users')->where({username => $filter->{user}})->fields(['user_id'])}}      if $filter->{user};
    push @and => {project_id => {-in => $orm->handle('projects')->where({name => $filter->{project}})->fields(['project_id'])}} if $filter->{project};
    push @and => {pinned     => $filter->{pinned}} if defined $filter->{pinned};

    my $fields = Test2::Harness::UI::Controller::Filter->RUN_FIELDS;
    for my $kind (sort keys %$fields) {
        my $vals = $filter->{$kind} or next;
        push @and => {run_id => {-in => $self->_run_field_runs($kind, $vals, $filter->{match}->{$kind})}};
    }

    push @and => $self->_date_bounds($filter);

    return @and;
}

# A subquery for the runs whose machine or branch is one of the raw values. With $match, it finds the runs whose
# value matches one of them. A match never finds the value the plugins write when they found nothing.
sub _run_field_runs {
    my $self = shift;
    my ($kind, $raw, $match) = @_;

    my $class = 'Test2::Harness::UI::Controller::Filter';
    my $name  = $class->RUN_FIELDS->{$kind};
    my $runs  = $self->orm->handle('run_fields')->fields(['run_id']);
    return $runs->where({name => $name, raw => $raw}) unless $match;
    return $runs->where({name => $name, raw => {'!=' => $class->NO_VALUE->{$kind}}})->and($class->match_sql($kind, $match, $raw));
}

# Dates bound the run_ord of the list: from the first run added on or after the start of 'from' to the last run
# added before the end of 'to'. If no run is in range nothing matches, since run_ord is never NULL.
sub _date_bounds {
    my $self = shift;
    my ($filter) = @_;

    my $runs = $self->orm->handle('runs')->fields(['run_ord'])->limit(1);
    my @and;

    if (my $from = $filter->{from}) {
        my $first = $runs->where({added => {'>=' => $from}})->order_by({-asc => 'added'})->one;
        push @and => {run_ord => $first ? {'>=' => $first->field('run_ord')} : undef};
    }

    if (my $end = $filter->{to}) {
        my $last = $runs->where({added => {'<' => $end}})->order_by({-desc => 'added'})->one;
        push @and => {run_ord => $last ? {'<=' => $last->field('run_ord')} : undef};
    }

    return @and;
}

sub _has_run {
    my $self = shift;
    my ($where) = @_;
    return $self->orm->handle('runs')->where($where)->fields(['run_ord'])->limit(1)->one ? 1 : 0;
}

sub _poll_jobs {
    my $self = shift;
    my ($run, $set, $out, $job) = @_;

    # A job view shows the one job.
    my $scope = $job ? {job_key => $job->field('job_key')} : {run_id => $run->field('run_id')};

    $set //= {};
    $out->{job} = defined($set->{since}) && !defined($set->{offset}) ? $self->_changes(job => $scope, $set) : $self->_job_page($scope, $set, $run);

    # Once the run is complete its jobs no longer change, even those an aborted run left unfinished. Pages still to
    # come need the track, so the last page can send what changed.
    $out->{job}->{track} = {} if $run->complete && !$out->{job}->{more};
}

# A page of the jobs there were at the first page (POD NOTE 10). On a running run the track starts with every
# unfinished job, read before the first page: a job that finishes in between is then tracked and reaches the browser.
# If that list were read after the page, the job could move onto a page already sent and never be sent. A changing
# job only moves up the order, so a job that does not change is never skipped.
sub _job_page {
    my $self = shift;
    my ($scope, $set, $run) = @_;

    my $orm    = $self->orm;
    my $offset = $set->{offset} // 0;
    my $since  = $set->{since};
    my %track  = %{$set->{track} // {}};

    unless (defined $since) {
        my $last = $orm->handle('jobs')->where($scope)->fields(['job_ord'])->order_by({-desc => 'job_ord'})->limit(1)->one;
        $since = $last ? $last->field('job_ord') : 0;
    }

    my @open = $offset || $run->complete ? () : $orm->handle('jobs')->where({%$scope, job_ord => {'<=' => $since}, status => [qw/pending running/]})->fields(['job_key'])->all;

    my @jobs = $self->_jobs({%$scope, job_ord => {'<=' => $since}})->offset($offset)->limit(JOB_LIMIT + 1)->all;
    my $more = @jobs > JOB_LIMIT ? 1 : 0;
    pop @jobs if $more;

    @track{map { $self->_id(job => $_) } @open} = ('') x @open if $more;
    delete @track{map { $self->_id(job => $_) } @jobs};

    my $out  = $self->_render_set(job => \@jobs, [], {}, {});
    my $page = $out->{track};
    $out->{more} = $more;

    if ($more) {
        $out->{track}  = {%track, %$page};
        $out->{since}  = $since;
        $out->{offset} = $offset + @jobs;
        return $out;
    }

    my $tail = $self->_changes(job => $scope, {since => $since, track => \%track});
    push @{$out->{items}} => @{$tail->{items}};
    $out->{changed} = $tail->{changed};
    $out->{track}   = {%{$tail->{track}}, %$page};
    $out->{since}   = $tail->{since};
    return $out;
}

sub _poll_events {
    my $self = shift;
    my ($job, $set, $out) = @_;

    $set //= {};
    my $since = $set->{since};

    # A finished job opens with its top level events, and its later pages keep to them. A view that watched it
    # run keeps every event it was sent.
    my $top = $job->complete && (!defined($since) || $set->{top}) ? 1 : 0;

    # A finished job gets no new events, so its pages follow event order. Otherwise they follow insert_ord, since
    # events can be inserted out of event order, and each page is shown in event order.
    my $cursor = $top ? 'event_ord' : 'insert_ord';

    my %where = (job_key => $job->field('job_key'), $top ? (nested => 0) : ());
    $where{$cursor} = {'>' => $since} if defined $since;

    my $orm    = $self->orm;
    my $class  = 'Test2::Harness::UI::ORM::Table::Event';
    my @events = $orm->handle('events')->where(\%where)->fields($class->line_fields($orm))->order_by({-asc => $cursor})->limit(EVENT_LIMIT + 1)->all;
    my $more   = @events > EVENT_LIMIT ? 1 : 0;
    pop @events if $more;
    @events = sort { $a->field('event_ord') <=> $b->field('event_ord') } @events;

    my $max = $since // 0;
    for my $event (@events) {
        my $ord = $event->field($cursor) // next;
        $max = $ord if $ord > $max;
    }

    my $orphans = @events ? $class->orphan_ids($orm->handle('events')->where({event_id => {-in => [map { $_->field('event_id') } @events]}})) : {};

    $out->{event} = {
        items => [map { $_->line_data(has_orphan => $orphans->{$_->field('event_id')}) } @events],
        since => $max,
        more  => $more,
        top   => $top,
    };
}

# New items of the scope since the cursor, and the tracked ones that changed. With $recheck, the new runs and the
# $recheck newest runs of the scope at or below the cursor are tracked even when finished, so a run that came to match late is sent
# once it does, and no run is sent twice.
sub _changes {
    my $self = shift;
    my ($kind, $scope, $set, $recheck) = @_;

    my $since = $set->{since};
    my $track = $set->{track} // {};

    my @ids = grep { looks_like_uuid($_) } keys %$track;

    my (@new, @tracked, %keep);
    if ($kind eq 'run') {
        @new = $self->_runs({%$scope, defined($since) ? (run_ord => {'>' => $since}) : ()})->limit(NEW_RUN_LIMIT)->all;

        if ($recheck && defined($since)) {
            @tracked = $self->_runs({%$scope, run_ord => {'<=' => $since}})->limit($recheck)->all;
            %keep    = map  { ($self->_id(run => $_) => 1) } @new, @tracked;
            @ids     = grep { !$keep{$_} } @ids;
        }

        push @tracked => $self->_runs({run_id => {-in => \@ids}})->all if @ids;
    }
    else {
        @new     = $self->_jobs({%$scope, defined($since) ? (job_ord => {'>' => $since}) : ()})->all;
        @tracked = $self->_jobs({job_key => {-in => \@ids}})->all if @ids;
    }

    my $out = $self->_render_set($kind, \@new, \@tracked, $track, \%keep);
    $out->{since} = $since if defined($since) && $since > $out->{since};
    return $out;
}

sub _runs {
    my $self = shift;
    my ($where, $order) = @_;

    my $orm    = $self->orm;
    my @fields = grep { $_ ne 'parameters' } sort keys %{$orm->db_map->table_ref('runs')->{fields}};
    return $orm->handle('runs')->where($where)->fields(\@fields)->order_by($order // {-desc => 'run_ord'});
}

sub _jobs {
    my $self = shift;
    my ($where) = @_;

    return $self->orm->handle('jobs')->where($where)->fields(\@JOB_FIELDS)->order_by(Test2::Harness::UI::ORM::Table::Job->list_order);
}

# Renders new and tracked rows in one batch. Tracked rows come back only if their signature changed. The new track
# holds the signature of every row still unfinished, and of the rows in %$keep, which the browser sends back on its
# next poll.
sub _render_set {
    my $self = shift;
    my ($kind, $new, $tracked, $old_track, $keep) = @_;

    my %is_new  = map  { ($self->_id($kind, $_) => 1) } @$new;
    my @tracked = grep { !$is_new{$self->_id($kind, $_)} } @$tracked;
    my @rows    = (@$new, @tracked);

    my $data = $kind eq 'run' ? Test2::Harness::UI::ORM::Table::Run->batch_json(\@rows, null_fields => ['parameters']) : Test2::Harness::UI::ORM::Table::Job->batch_glance_data(\@rows);

    my $ord_field = $kind eq 'run' ? 'run_ord' : 'job_ord';
    my $out       = {items => [], changed => [], track => {}, since => 0};

    for my $i (0 .. $#rows) {
        my $row  = $rows[$i];
        my $item = $data->[$i];
        my $id   = $self->_id($kind, $row);
        my $sig  = md5_hex(encode_canon_json($item));
        my $ord  = $row->field($ord_field) // 0;

        $out->{since} = $ord if $ord > $out->{since};
        $out->{track}->{$id} = $sig unless $row->complete && !$keep->{$id};

        if ($is_new{$id}) {
            push @{$out->{items}} => $item;
        }
        elsif ($sig ne ($old_track->{$id} // '')) {
            push @{$out->{changed}} => $item;
        }
    }

    return $out;
}

sub _id {
    my $self = shift;
    my ($kind, $row) = @_;
    return lc $row->field($kind eq 'run' ? 'run_id' : 'job_key');
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Poll - Returns the runs, jobs, and events that changed since the browser last asked.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. The main page
(L<Test2::Harness::UI::Controller::View>) polls these routes for runs, jobs,
and events. Each request is short: it returns what is new or changed since the
cursors the browser sends, and the browser stops polling when nothing it shows
can change any more.

=for highlighter language=json

    POST /poll/proj
    {"run": {"since": 1042, "track": {"0193...": "5f2c..."}}}

    {
      "run": {
        "items":   [{"run_id": "0193...", "status": "running", ...}],
        "changed": [{"run_id": "0193...", "status": "complete", ...}],
        "since":   1043,
        "track":   {"0193...": "9ab1..."}
      },
      "unfinished": 1
    }

=over 4

=item C</poll>

=item C</poll/:id>

The newest runs. When C<:id> names a project or user, by name or id, the
newest runs of that project or user.
If C<:id> is a run id, that run and its jobs.

=item C</poll/run/:run_id>

The run alone.

=item C</poll/:run_id/:job>

=item C</poll/:run_id/:job/:try>

The run, the job, and the job's events.

=back

=head1 NOTES

=over 4

=item 1.

The body is an optional JSON object with a key for each kind the route
returns: C<run>, C<job>, and C<event>. Under it, C<since> is the cursor the
last response gave, and C<track> (runs and jobs) is the C<track> the last
response gave. With no body, each kind starts over.

=item 2.

Each kind in the response holds C<items> (the rows new since C<since>),
C<changed> (the tracked rows whose shown data changed), and the next
C<since>. Runs and jobs also hold the next C<track>, an id and signature for
each unfinished row. C<unfinished> is true while anything shown can still change.

=item 3.

A list of runs shows a page of 25 runs, newest first. The query parameter
Set C<count> for another page size. If C<count> is over 250, the server uses
250. Without C<since>, give C<before> or C<after> (a C<run_ord>) for the page
of runs just older or newer than that run. C<more> says whether older
runs exist, and C<newer> whether newer ones do. If no page of C<count> runs
fits between C<after> and the newest run, the newest page is sent, with
C<newer> false. With C<since>, a poll sends at most 100 new runs and ignores
C<count>.

=item 4.

A list of runs takes filters in the query string, on every page and poll:

=for highlighter language=text

    POST /poll/proj?user=alice&user=bob&branch=main&from=2026-12-01&to=2026-12-04&tz_offset=480

C<user> and C<project> are names. C<machine> is the hostname in the run
field C<sys>, and C<branch> the branch in the run field C<git>. Each may be
given more than once, and a run must match one value of every kind given. A
run without the field never matches C<machine> or C<branch>.

C<machine_match> and C<branch_match> say how C<machine> and C<branch> match:
C<exact> (the default) matches the whole value, C<prefix> its start,
C<postfix> its end, and C<partial> any part. All but C<exact> ignore case,
match a machine by its full hostname or its short name (the run field's
C<details>, as the list shows it), and never match C<system info> or C<HEAD>, the values the plugins write when they
find nothing. C<%> and C<_> in the text match only themselves.

=for highlighter language=text

    POST /poll?machine=-x4&machine_match=postfix

With
C<pinned=yes> the list holds only pinned runs, and with C<pinned=no> only
runs that are not pinned. Without C<pinned> it holds both.

=item 5.

A run's C<sys> or C<git> field can be written after the run. While
C<machine> or C<branch> is given, each poll also checks the newest matching
runs at or below C<since> again, as many as the page holds (C<count>, at most
50), and C<track> holds them and the new runs whether finished or not. If a run comes to match after the last poll, it is sent in C<changed>.

=item 6.

C<from> and C<to> are days, as C<YYYY-MM-DD>, in the zone C<tz_offset> names
(minutes behind UTC, as the browser's C<Date.getTimezoneOffset()> returns
them). Without C<tz_offset> they are UTC days. C<to> includes its whole day.
Either may be given alone.

=item 7.

Dates bound the list by C<run_ord>: it runs from the first run added on or
after the start of C<from> to the last run added before the end of C<to>. If
a run's C<added> time is out of step with its C<run_ord>, or falls in the same
second as the run at the bound, it may be left out or let in near either end.

=item 8.

Answers 400 for an empty value or one over 255 characters, a C<pinned>
other than C<yes> or C<no>, a C<machine_match> or C<branch_match> other than
C<exact>, C<prefix>, C<postfix>, or C<partial>, or a C<tz_offset> that is not whole minutes
from -1440 to 1440. It also answers
400 for a date that is not C<YYYY-MM-DD>, does not exist, or is outside the
years 1000 to 9998.

=item 9.

Events come at most 1000 per request, and C<more> says whether more are
waiting. A complete job starts with its top level events only, and C<top>
says so. Send C<top> back with C<since> to keep later pages to them, in event
order. Events never change, so only new ones are sent.

=item 10.

When a run view opens, its jobs come at most 500 per request, in the job
list's order with failed jobs first, and C<more> says whether more are
waiting. Send back C<since>, C<track>, and C<offset> as the last response
gave them to get the next page.
The pages hold the jobs the run had when the first page was sent. The last
page also holds the jobs added since, and in C<changed> the jobs that changed
after a page sent them. Once C<more> is false, polls send only new and changed
jobs.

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
