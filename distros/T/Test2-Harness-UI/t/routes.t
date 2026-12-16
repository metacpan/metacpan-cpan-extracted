# Test origin: AI
use Test2::V0;
use lib 't/lib';

use File::Temp qw/tempdir/;
use IO::Compress::Gzip qw/gzip $GzipError/;
use HTTP::Request::Common qw/GET POST/;
use Plack::Test;

use Test2::Harness::Util::JSON qw/decode_json encode_json/;
use Test2::Harness::UI::Test qw/do_for_all_dbs db_config/;
use Test2::Harness::UI::UUID qw/uuid_legacy_bin/;

# A route smoke test: every controller answers from a small database loaded through the ORM.

# Old MySQL installs showed $OLD for a row whose stored bytes now read as $NOW.
my $OLD = '6ccd780c-baba-1026-9564-5b8c656024db';
my $NOW = '1026baba-6ccd-780c-9564-5b8c656024db';

do_for_all_dbs {
    my ($db, $set) = @_;

    my $config = db_config($db, legacy_uuid_lookup => 1);
    require Test2::Harness::UI::ORM;
    Test2::Harness::UI::ORM->build_schema(credentials => {dsn => $config->dbi_dsn, user => $config->dbi_user, pass => $config->dbi_pass});

    my $ids = load_fixture($config->orm, $set);

    require Test2::Harness::UI;
    my $app  = Test2::Harness::UI->new(config => $config)->to_app;
    my $test = Plack::Test->create($app);

    my %cookies;
    my $req = sub {
        my ($req) = @_;
        $req->header(Cookie => join '; ' => map { "$_=$cookies{$_}" } keys %cookies) if %cookies;
        my $res = $test->request($req);
        $cookies{id} = $1 if ($res->header('Set-Cookie') // '') =~ m/\bid=([^;]+)/;
        return $res;
    };
    my $get  = sub { $req->(GET(@_)) };
    my $json = sub {
        my ($res, $name) = @_;
        is($res->code, 200, "$name: 200") or diag($res->decoded_content);
        return decode_json($res->decoded_content);
    };
    my $jsonl = sub {
        my ($res, $name) = @_;
        is($res->code, 200, "$name: 200") or diag($res->decoded_content);
        return [map { decode_json($_) } grep { m/\S/ } split m/\n/, $res->decoded_content];
    };

    subtest html_pages => sub {
        for my $path ('/', "/view/$ids->{run}", "/view/$ids->{run}/$ids->{job_b}", '/view/proj', '/user', '/upload', "/project/proj", "/resources/$ids->{run}", "/interactions/$ids->{event_mid}", "/lookup/$ids->{run}") {
            my $res = $get->($path);
            is($res->code, 200, "GET $path") or diag($res->decoded_content);
            like($res->decoded_content, qr/<html/i, "$path is a page");
        }

        {
            # This checkout's templates, not an installed copy.
            local $ENV{T2_HARNESS_UI_ENV} = 'dev';
            like($get->('/')->decoded_content, qr/is_run_list = true;/, "A run list sends its page size");
            my $html = $get->("/view/$ids->{run}")->decoded_content;
            my $v    = quotemeta(Test2::Harness::UI->VERSION);
            like($html, qr{src="[^"]*js/main\.js\?v=$v"},    "Script URLs carry the version, so an upgrade is fetched again");
            like($html, qr{src="[^"]*js/view\.js\?v=$v"},    "added scripts too");
            like($html, qr{href="[^"]*css/main\.css\?v=$v"}, "and style URLs");
            unlike($html, qr{(?:src|href)="[^"]*/(?:js|css)/[^"?]+"}, "No script or style URL lacks it");
            like($get->("/view/$ids->{run}")->decoded_content, qr/is_run_list = false;/,                                                          "A run view does not");
            like($get->("/view/$ids->{run}")->decoded_content, qr{<li class="last_filter" style="display: none"><a href="">Last filter</a></li>}, "The header has the Last filter link, hidden until the browser has one");
        }

        is($get->('/view/' . $OLD)->code, 200, "A run found by its old MySQL id");
        is($get->('/run/nope')->code,     404, "A bad id is a 404");
        is($get->('/job/nope')->code,     404, "A bad job id is a 404");
    };

    subtest runs => sub {
        my $run = $json->($get->("/run/$ids->{run}"), 'run');
        is($run->{run_id},                         $ids->{run},          "run_id");
        is($run->{user},                           'alice',              "user name");
        is($run->{project},                        'proj',               "project name");
        is([map { $_->{name} } @{$run->{fields}}], [qw/coverage other/], "short run fields");

        # Field lists are ordered by name, whatever order the rows went in.
        my $orm   = $config->orm;
        my @added = (
            $orm->insert(run_fields => {run_id  => $ids->{run},   name => 'a'}),
            $orm->insert(job_fields => {job_key => $ids->{job_b}, name => 'z'}),
            $orm->insert(job_fields => {job_key => $ids->{job_b}, name => 'a'}),
        );
        is([map { $_->{name} } @{$json->($get->("/run/$ids->{run}"),   'run with a new field')->{fields}}], [qw/a coverage other/], "run fields by name");
        is([map { $_->{name} } @{$json->($get->("/job/$ids->{job_b}"), 'job with new fields')->{fields}}],  [qw/a jf z/],           "job fields by name");
        $_->delete for @added;

        is($json->($get->("/run/$OLD"), 'legacy run')->{run_id}, $NOW, "A legacy id finds the run");

        is($json->($get->("/run/field/$ids->{run_field}"), 'run field')->{name}, 'other', "run field");
        is($json->($get->("/job/field/$ids->{job_field}"), 'job field')->{name}, 'jf',    "job field");

        my $job = $json->($get->("/job/$ids->{job_b}"), 'job by key');
        is($job->{job_key},                                                            $ids->{job_b}, "job by key");
        is($job->{short_file},                                                         'b.t',         "job short_file");
        is($json->($get->("/job/$ids->{job_b_id}/0"), 'job by id and try')->{job_key}, $ids->{job_b}, "job by id and try");

        my $recent = $json->($get->('/recent/proj/alice'), 'recent');
        is([map { $_->{run_id} } @$recent], [$ids->{run2}, $ids->{run}, $NOW], "recent runs, newest first");
        is($recent->[1]->{added},           '2024-01-02T10:00:00Z',            "added is UTC ISO 8601");

        is($json->($get->("/rerun/$ids->{run}"), 'rerun')->{'t/b.t'}->{fail}, 1, "rerun data");
        ok($json->($get->('/rerun/proj/alice'),  'rerun by names'), "rerun by project and user");

        my $files = $json->($get->("/failed/$ids->{run}/json"), 'failed json');
        is([map { $_->{file} } @{$files->{failures}}],    ['t/b.t'],        "failed files");
        is($files->{failures}->[0]->{subtests},           ['outer'],        "failed subtests");
        is([map { $_->{name} } @{$files->{fields}}],      ['other'],        "run fields without coverage");
        is($get->("/files/$ids->{run}")->decoded_content, "t/a.t\nt/b.t\n", "files as text");

        $files = $json->($get->("/files/$ids->{run}/json"), 'files json');
        my %job_fields = map {
            $_->{file} => [map { $_->{name} } @{$_->{fields}}]
        } @{$files->{passes}}, @{$files->{failures}};
        is(\%job_fields, {'t/a.t' => ['ja'], 't/b.t' => ['jf']}, "each file lists its own job's fields, without timing fields");

        ok($json->($get->('/files/proj/1'), 'files by project index'), "files by project and index");

        # The fixture's runs are older than the most days durations reach back (t/durations.t covers them).
        is($json->($get->('/durations/proj?content-type=application/json&days=365'), 'durations'), {},                           "durations");
        is($json->($get->('/durations/proj/median?content-type=application/json'),   'longest'),   {lookup => {}, sorted => []}, "longest durations");

        my $bin = $get->("/binary/$ids->{binary}");
        is($bin->code,    200,           "binary");
        is($bin->content, "\x00\xffpng", "binary data");

        my $dl = $get->("/download/$ids->{run}");
        is($dl->code,    200,        "download");
        is($dl->content, 'log data', "download data");

        my $cov = $jsonl->($get->("/coverage/proj"), 'coverage');
        is($cov->[0]->{files},                                                        {'lib/Foo.pm' => {foo => ['x']}}, "coverage by project");
        is($jsonl->($get->("/coverage/$ids->{run}"), 'coverage by run')->[0]->{test}, 't/a.t',                          "coverage by run");
        is($get->('/coverage/01234567-89ab-7def-8123-0000000000ff')->code,            404,                              "Coverage of an unknown run is a 404");

        is([map { $_ } @{$jsonl->($get->('/query/projects'), 'query')}], ['proj'], "project list");
    };

    subtest events => sub {
        my $event = $json->($get->("/event/$ids->{event_outer}"), 'event');
        is($event->{event_id}, $ids->{event_outer}, "single event");
        ok($event->{lines}, "rendered lines");
        is($event->{orphan}, undef, "no orphan data");

        my $kids = $jsonl->($get->("/event/$ids->{event_outer}/events"), 'children');
        is([map { $_->{event_id} } @$kids], [$ids->{event_inner}], "direct children");

        my $st = $jsonl->($get->("/event/$ids->{event_outer}/events?load_subtests=1"), 'subtest');
        is([map { $_->{event_id} } @$st], [$ids->{event_inner}, $ids->{event_deep}], "every event inside the subtest");
        ok($st->[0]->{loading_subtest}, "st_line_data");

        $st = $jsonl->($get->("/event/$ids->{event_inner}/events?load_subtests=1"), 'nested subtest');
        is([map { $_->{event_id} } @$st],                                                     [$ids->{event_deep}],                 "A nested subtest ends at the next shallower event");
        is([@{$st->[0]}{qw/orphan facets lines/}],                                            [1, 0, [['harness', 'HARNESS', '']]], "An event with only an orphan is flagged and shows an empty line");
        is($jsonl->($get->("/event/$ids->{event_bin}/events?load_subtests=1"), 'last event'), [],                                   "The last event of a job has an open end");

        my $lines = $jsonl->($get->("/interactions/data/$ids->{event_mid}/5"), 'interactions');
        is([(map { $_->{type} } @$lines)[0 .. 3]], [qw/run job event count/], "interactions start with the event's run, job, event, and count");
        is($lines->[2]->{data}->{orphan},          1,                         "The event's orphan flag");
        is($lines->[3]->{data},                    1,                         "one other job ran at the time");
        ok((grep { $_->{type} eq 'job' && $_->{data}->{job_key} eq $ids->{job_a} } @$lines), "the overlapping job");
        is([map { $_->{data}->{event_id} } grep { $_->{type} eq 'event' } @$lines[4 .. $#$lines]], [$ids->{event_a}, $ids->{event_a_st}], "nested events of the other job show their top-level subtest once");

        my $look = $jsonl->($get->("/lookup/data/$ids->{event_mid}"), 'lookup event');
        is([map { $_->{type} } @$look], [qw/run job event/], "lookup by event id");
        $look = $jsonl->($get->("/lookup/data/$ids->{job_b_id}"), 'lookup job');
        is([map { $_->{type} } @$look], [qw/run job/], "lookup by job id");
    };

    subtest polls => sub {
        my $orm  = $config->orm;
        my $poll = sub {
            my ($path, $body, $name) = @_;
            my @content = $body ? (Content_Type => 'application/json', Content => encode_json($body)) : ();
            return $json->($req->(POST($path, @content)), $name);
        };
        my $ids_of = sub {
            [map { $_->{$_[1]} } @{$_[0]}]
        };

        my $out = $poll->("/poll/$ids->{run}", undef, 'run view');
        is($ids_of->($out->{run}->{items}, 'run_id'),  [$ids->{run}],                  "the run");
        is($out->{run}->{items}->[0]->{parameters},    undef,                          "run parameters are not sent");
        is($out->{run}->{items}->[0]->{added},         '2024-01-02T10:00:00Z',         "times are UTC ISO 8601");
        is($ids_of->($out->{job}->{items}, 'job_key'), [$ids->{job_b}, $ids->{job_a}], "two jobs, newest first");
        is($out->{unfinished},                         0,                              "A complete run is not polled again");
        ok(!exists $out->{event}, "no events in a run view");

        $out = $poll->("/poll/$ids->{run}/$ids->{job_b}", undef, 'job view');
        my @events = @{$out->{event}->{items}};
        is($ids_of->(\@events, 'event_id'),                        [$ids->{event_outer}, $ids->{event_mid}, $ids->{event_bin}], "top level events of a finished job, in order");
        is((grep { $_->[0] eq 'binary' } @{$events[-1]->{lines}}), 1,                                                           "binary line");
        is($ids_of->(\@events, 'orphan'),                          [0, 1, 0],                                                   "orphan flags");
        is($ids_of->($out->{job}->{items}, 'job_key'),             [$ids->{job_b}],                                             "the job alone");
        is($out->{unfinished},                                     0,                                                           "A finished job is not polled again");

        # A list of runs: new runs since the cursor, and the tracked unfinished ones that changed.
        my $list = $poll->('/poll/proj', undef, 'project runs');
        is($ids_of->($list->{run}->{items}, 'run_id'), [$ids->{run2}, $ids->{run}, $NOW], "runs of a project, newest first");
        is([keys %{$list->{run}->{track}}],            [$ids->{run2}],                    "the running run is tracked");
        is($list->{run}->{more},                       0,                                 "no older runs");
        is($list->{unfinished},                        1,                                 "unfinished");

        my $cursor = {run => {since => $list->{run}->{since}, track => $list->{run}->{track}}};
        $out = $poll->('/poll/proj', $cursor, 'nothing new');
        is([@{$out->{run}}{qw/items changed/}], [[], []],                "nothing new or changed");
        is($out->{run}->{since},                $cursor->{run}->{since}, "same cursor");

        my $new_run = $orm->insert(runs => {user_id => $ids->{alice}, project_id => $ids->{project}, status => 'complete', added => '2024-02-01 00:00:00'})->field('run_id');
        $orm->handle('runs')->where({run_id => $ids->{run2}})->update({status => 'complete', passed => 3});

        $out = $poll->('/poll/proj', $cursor, 'new and changed');
        is($ids_of->($out->{run}->{items}, 'run_id'),   [$new_run],     "the new run");
        is($ids_of->($out->{run}->{changed}, 'run_id'), [$ids->{run2}], "the run that changed");
        is($out->{run}->{changed}->[0]->{passed},       3,              "with its new data");
        is($out->{run}->{track},                        {},             "nothing left to track");
        ok($out->{run}->{since} > $cursor->{run}->{since}, "the cursor moved");
        is($out->{unfinished}, 0, "nothing unfinished");

        is($ids_of->($poll->("/poll/$ids->{alice}", undef, 'user runs')->{run}->{items}, 'run_id'), [$new_run, $ids->{run2}, $ids->{run}, $NOW], "runs of a user");
        is($ids_of->($poll->('/poll',               undef, 'all runs')->{run}->{items},  'run_id'), [$new_run, $ids->{run2}, $ids->{run}, $NOW], "all runs");

        $orm->handle('runs')->where({run_id => $new_run})->delete;
        $orm->handle('runs')->where({run_id => $ids->{run2}})->update({status => 'running', passed => undef});

        # Pages of older and newer runs.
        my $page = $json->($get->('/poll/proj?count=1'), 'newest page');
        is($ids_of->($page->{run}->{items}, 'run_id'), [$ids->{run2}], "the newest page");
        is($page->{run}->{more},                       1,              "older runs exist");
        is($page->{run}->{newer},                      0,              "nothing newer");
        my $ord = $page->{run}->{items}->[0]->{run_ord};
        $page = $json->($get->("/poll/proj?count=1&before=$ord"), 'older page');
        is($ids_of->($page->{run}->{items}, 'run_id'), [$ids->{run}], "the next older page");
        is([@{$page->{run}}{qw/more newer/}],          [1, 1],        "with runs older and newer");
        $ord  = $page->{run}->{items}->[0]->{run_ord};
        $page = $json->($get->("/poll/proj?before=$ord"), 'oldest page');
        is($ids_of->($page->{run}->{items}, 'run_id'), [$NOW], "the oldest page");
        is([@{$page->{run}}{qw/more newer/}],          [0, 1], "nothing older");

        my $oldest = $page->{run}->{items}->[0]->{run_ord};
        $page = $json->($get->("/poll/proj?count=1&after=$oldest"), 'newer page');
        is($ids_of->($page->{run}->{items}, 'run_id'), [$ids->{run}], "the page just newer");
        is([@{$page->{run}}{qw/more newer/}],          [1, 1],        "with runs older and newer");
        $page = $json->($get->("/poll/proj?count=1&after=$ord"), 'newest page by after');
        is($ids_of->($page->{run}->{items}, 'run_id'), [$ids->{run2}], "A page that reaches the newest run is the newest page");
        is([@{$page->{run}}{qw/more newer/}],          [1, 0],         "with nothing newer");
        $page = $json->($get->("/poll/proj?count=2&after=$oldest"), 'newest page of two');
        is($ids_of->($page->{run}->{items}, 'run_id'), [$ids->{run2}, $ids->{run}], "the newest page holds the newer runs");
        $page = $json->($get->("/poll/proj?before=$oldest"), 'past the oldest');
        is($page->{run}->{items},             [],     "no runs");
        is([@{$page->{run}}{qw/more newer/}], [0, 1], "only newer ones");

        is($get->("/poll/proj?before=$ord&after=$ord")->code, 400, "before and after together");
        is($get->('/poll/proj?after=x')->code,                400, "after must be a number");

        is($get->('/poll/proj?count=0')->code,                                                    400, "count must be positive");
        is($get->('/poll/proj?before=x')->code,                                                   400, "before must be a number");
        is($req->(POST('/poll/proj', Content => '[1]'))->code,                                    400, "The body must be an object");
        is($req->(POST('/poll/proj', Content => '{"run":{"since":"x"}}'))->code,                  400, "since must be a number");
        is($req->(POST('/poll/proj', Content => '{"run":{"since":99999999999999999999}}'))->code, 400, "since must fit a bigint");
        is($get->('/poll/proj?before=99999999999999999999')->code,                                400, "before must fit a bigint");
        is($req->(POST('/poll/proj?count=1', Content => '{"run":[1]}'))->code,                    400, "run must be an object, even with count");

        # Page sizes: 25 runs unless count asks for up to 250.
        my $big   = $orm->insert(projects => {name => 'big', owner => $ids->{alice}})->field('project_id');
        my @big   = reverse map { $orm->insert(runs => {user_id => $ids->{alice}, project_id => $big, status => 'complete', added => '2024-03-01 00:00:00'})->field('run_id') } 1 .. 260;
        my $sized = sub { $ids_of->($json->($get->($_[0]), $_[0])->{run}->{items}, 'run_id') };
        is($sized->('/poll/big'),           [@big[0 .. 24]],  "25 runs by default");
        is($sized->('/poll/big?count=10'),  [@big[0 .. 9]],   "10 runs");
        is($sized->('/poll/big?count=250'), [@big[0 .. 249]], "250 runs");
        is($sized->('/poll/big?count=251'), [@big[0 .. 249]], "A count over 250 gets 250 runs");

        $page = $json->($get->('/poll/big?count=10'),                                               'a page of 10');
        $page = $json->($get->("/poll/big?count=10&before=$page->{run}->{items}->[-1]->{run_ord}"), 'the next 10');
        is($ids_of->($page->{run}->{items}, 'run_id'), [@big[10 .. 19]], "Older keeps the page size");
        $page = $json->($get->("/poll/big?count=10&before=$page->{run}->{items}->[-1]->{run_ord}"), 'the third 10');
        $page = $json->($get->("/poll/big?count=10&after=$page->{run}->{items}->[0]->{run_ord}"),   'back to the second 10');
        is($ids_of->($page->{run}->{items}, 'run_id'), [@big[10 .. 19]], "Newer keeps the page size");
        is([@{$page->{run}}{qw/more newer/}],          [1, 1],           "with runs older and newer");

        # The newest page of 250 polls for new runs like any other.
        $page = $poll->('/poll/big?count=250', undef, 'a live page of 250');
        my $new_big = $orm->insert(runs => {user_id => $ids->{alice}, project_id => $big, status => 'running', added => '2024-03-02 00:00:00'})->field('run_id');
        $out = $poll->('/poll/big?count=250', {run => {since => $page->{run}->{since}, track => $page->{run}->{track}}}, 'a poll of the page of 250');
        is($ids_of->($out->{run}->{items}, 'run_id'), [$new_big], "the new run");
        is([keys %{$out->{run}->{track}}],            [$new_big], "and it is tracked");

        # A poll sends at most 100 new runs, whatever the page size.
        $out = $poll->('/poll/big?count=250', {run => {since => $page->{run}->{items}->[-1]->{run_ord}}}, 'a poll with 250 new runs');
        is($ids_of->($out->{run}->{items}, 'run_id'), [$new_big, @big[0 .. 98]], "the newest 100 new runs");

        $orm->handle('runs')->where({project_id => $big})->delete;
        $orm->handle('projects')->where({project_id => $big})->delete;

        # A running run's jobs, and a running job's events.
        my $run2 = $poll->("/poll/$ids->{run2}", undef, 'running run');
        is($run2->{job}->{items}, [], "no jobs yet");
        is($run2->{unfinished},   1,  "unfinished");
        $cursor = {map { ($_ => {since => $run2->{$_}->{since}, track => $run2->{$_}->{track}}) } qw/run job/};

        my $new_job = $orm->insert(jobs => {job_id => '01234567-89ab-7def-8123-00000000000c', job_ord => 1, run_id => $ids->{run2}, status => 'running'})->field('job_key');
        $out = $poll->("/poll/$ids->{run2}", $cursor, 'new job');
        is($ids_of->($out->{job}->{items}, 'job_key'), [$new_job], "A job added to a run that had none");
        is([keys %{$out->{job}->{track}}],             [$new_job], "and tracked");
        is($out->{run}->{changed},                     [],         "The run did not change");
        $cursor = {map { ($_ => {since => $out->{$_}->{since}, track => $out->{$_}->{track}}) } qw/run job/};

        my $job_view = $poll->("/poll/$ids->{run2}/$new_job", undef, 'running job');
        is($job_view->{event}->{items}, [], "no events yet");
        is($job_view->{unfinished},     1,  "unfinished");
        my $ev_cursor = {event => {since => $job_view->{event}->{since}}};

        my $ev1 = $orm->insert(events => {job_key => $new_job, event_ord => 1, nested => 0, facets => {assert => {pass => 1, details => 'one'}}})->field('event_id');
        my $ev2 = $orm->insert(events => {job_key => $new_job, event_ord => 2, nested => 1, facets => {assert => {pass => 1, details => 'two'}}})->field('event_id');
        $out = $poll->("/poll/$ids->{run2}/$new_job", $ev_cursor, 'new events');
        is($ids_of->($out->{event}->{items}, 'event_id'), [$ev1, $ev2], "A running job sends every new event, nested too");
        $ev_cursor = {event => {since => $out->{event}->{since}}};
        is($poll->("/poll/$ids->{run2}/$new_job", $ev_cursor, 'no new events')->{event}->{items}, [], "and each event once");

        # Events come 1000 at a time. A finished job's later pages keep to its top level events.
        my @many = map { {job_key => $new_job, event_ord => 2 + $_, nested => $_ % 2, facets => {assert => {pass => 1, details => "e$_"}}} } 1 .. 2002;
        $orm->handle('events')->insert_many(\@many);
        $out = $poll->("/poll/$ids->{run2}/$new_job", $ev_cursor, 'a page of events');
        is(scalar(@{$out->{event}->{items}}), 1000,   "one page");
        is([@{$out->{event}}{qw/more top/}],  [1, 0], "more are waiting, nested too");
        $out = $poll->("/poll/$ids->{run2}/$new_job", {event => {since => $out->{event}->{since}}}, 'next page');
        is(scalar(@{$out->{event}->{items}}), 1000, "the next page");
        $out = $poll->("/poll/$ids->{run2}/$new_job", {event => {since => $out->{event}->{since}}}, 'last page');
        is(scalar(@{$out->{event}->{items}}), 2, "the last page");
        is($out->{event}->{more},             0, "nothing more");

        # An event written last that comes first, as when a job's assertions are held back until it fails.
        my $early = $orm->insert(events => {job_key => $new_job, event_ord => 0, nested => 0, facets => {assert => {pass => 1, details => 'early'}}})->field('event_id');
        $orm->handle('jobs')->where({job_key => $new_job})->update({status => 'complete'});
        $out = $poll->("/poll/$ids->{run2}/$new_job", undef, 'a finished job with many events');
        is([@{$out->{event}}{qw/more top/}], [1, 1], "top level events only, and more of them");
        ok(!(grep { $_->{nested} } @{$out->{event}->{items}}), "no nested events");
        my @top = map { $_->field('event_id') } $orm->handle('events')->where({job_key => $new_job, nested => 0})->order_by('event_ord')->limit(1000)->all;
        is($ids_of->($out->{event}->{items}, 'event_id'), \@top,  "in event order, across pages too");
        is($top[0],                                       $early, "The event written last comes first");
        my $top_cursor = {event => {since => $out->{event}->{since}, top => 1}};
        $out = $poll->("/poll/$ids->{run2}/$new_job", $top_cursor, 'the next top level page');
        is(scalar(@{$out->{event}->{items}}), 3,      "the rest of the top level events");
        is([@{$out->{event}}{qw/more top/}],  [0, 1], "nothing more");
        ok(!(grep { $_->{nested} } @{$out->{event}->{items}}), "still no nested events");
        $orm->handle('events')->where({job_key => $new_job, event_ord => {-not_in => [1, 2]}})->delete;
        $orm->handle('jobs')->where({job_key => $new_job})->update({status => 'running'});

        $orm->handle('jobs')->where({job_key => $new_job})->update({status => 'complete', pass_count => 1});
        $out = $poll->("/poll/$ids->{run2}", $cursor, 'changed job');
        is($ids_of->($out->{job}->{changed}, 'job_key'), [$new_job], "The finished job is sent again");
        is($out->{job}->{track},                         {},         "and no longer tracked");
        is($out->{unfinished},                           1,          "The run is still running");

        # A job an aborted run left running never changes again.
        $orm->handle('jobs')->where({job_key => $new_job})->update({status => 'running'});
        $orm->handle('runs')->where({run_id  => $ids->{run2}})->update({status => 'broken'});
        $out = $poll->("/poll/$ids->{run2}/$new_job", $ev_cursor, 'running job of a broken run');
        is($out->{job}->{track}, {}, "The job is not tracked");
        is($out->{unfinished},   0,  "and the job view stops polling");
        $orm->handle('runs')->where({run_id => $ids->{run2}})->update({status => 'running'});

        $out = $poll->("/poll/run/$ids->{run2}", undef, 'run alone');
        is($ids_of->($out->{run}->{items}, 'run_id'), [$ids->{run2}], "/poll/run/:run_id sends the run");
        ok(!exists $out->{job}, "and no jobs");
        is($out->{unfinished}, 1, "The running run is unfinished");

        $orm->handle('events')->where({job_key => $new_job})->delete;
        $orm->handle('jobs')->where({job_key => $new_job})->delete;

        is($get->("/poll/$ids->{run}/" . '01234567-89ab-7def-8123-0000000000ff')->code, 404, "An unknown job is a 404");

        my $lines = $jsonl->($get->("/resources/data/$ids->{run}"), 'resource stamps');
        is($lines->[0],                                                                         {run_id => $ids->{run}},    "resources for the run");
        is(scalar(@{$lines->[1]->{stamps}}),                                                    1,                          "one batch");
        is($lines->[1]->{stamps}->[0]->[1],                                                     '2024-01-02T10:00:05.123Z', "The stamp is UTC ISO 8601");
        is($lines->[-1],                                                                        {complete => 1},            "and done");
        is($jsonl->($get->("/resources/data/$ids->{run}?since=$ids->{batch}"), 'newer stamps'), [{complete => 1}],          "no newer batches");
        is($get->("/resources/data/$ids->{run}?since=$NOW")->code,                              404,                        "A batch the run does not have is gone, as after a sweep");
        is($get->("/resources/data/$ids->{run}?since=x")->code,                                 400,                        "since must be a batch id");

        # A second batch with the same stamp is still sent, after the first.
        my $host    = $orm->handle('resource_batch')->where({resource_batch_id => $ids->{batch}})->first->field('host_id');
        my $twin    = $orm->insert(resource_batch => {resource_batch_id => '01234567-89ab-7def-8123-fffffffffff0', run_id => $ids->{run}, host_id => $host, stamp => '2024-01-02 10:00:05.1234'})->field('resource_batch_id');
        my ($first) = sort { $a cmp $b } lc($ids->{batch}), lc($twin);
        my $after   = $jsonl->($get->("/resources/data/$ids->{run}?since=$first"), 'same stamp');
        is([map { $_->[0] } map { @{$_->{stamps} // []} } @$after], [grep { $_ ne $first } lc($ids->{batch}), lc($twin)], "The other batch with the same stamp");
        $orm->handle('resource_batch')->where({resource_batch_id => $twin})->delete;

        my $res = $json->($get->("/resources/data/$ids->{run}/$ids->{batch}"), 'resources');
        is($res->{resources}->[0]->{resource}, 'My::Resource', "resource data");
        is($json->($get->("/resources/data/$NOW/$ids->{batch}"), 'other run')->{resources},                     [],              "A batch is not shown under another run");
        is($json->($get->("/resources/data/$OLD/$OLD"),          'legacy batch')->{resources}->[0]->{resource}, 'Old::Resource', "A legacy id finds the batch");
    };

    subtest project_stats => sub {
        my @stats = map { {type => $_} } qw/run_list coverage uncovered user_summary expensive_users expensive_files expensive_subtests/;
        my $res   = $req->(POST('/project/proj/stats', Content => encode_json(\@stats)));
        my %got   = map { $_->{type} => $_ } @{$jsonl->($res, 'stats')};

        is($got{$_}->{error},                                   undef,                "$_ has no error") for map { $_->{type} } @stats;
        is([map { $_->{run_id} } @{$got{run_list}->{runs}}],    [$ids->{run}],        "run_list");
        is($got{expensive_files}->{table}->{rows}->[0]->[1],    't/b.t',              "the most expensive file");
        is($got{expensive_subtests}->{table}->{rows}->[0]->[2], 'outer',              "the most expensive subtest");
        is($got{expensive_users}->{table}->{rows}->[0]->[1],    'alice',              "the most expensive user");
        is($got{uncovered}->{json},                             {'lib/Bar.pm' => []}, "uncovered");
        ok($got{coverage}->{chart}, "coverage chart");
        is([map { $_->[0]->[0] } @{$got{user_summary}->{pair_sets}}], ['User Summary', 'Run Summary', 'Job Summary', 'Subtest Summary'], "user summary");

        my @narrow = (
            {type => 'run_list', n          => 2},
            {type => 'run_list', users      => [$ids->{alice}]},
            {type => 'run_list', users      => [$ids->{alice}], n        => 2},              # alice's newest run, run2, has no reporting rows
            {type => 'run_list', start_date => '01/01/2024',    end_date => '01/02/2024'},
        );
        $res = $req->(POST('/project/proj/stats', Content => encode_json(\@narrow)));
        my @lists = @{$jsonl->($res, 'narrowed stats')};
        is([map { $_->{error} } @lists],         [undef, undef, undef, undef], "no errors");
        is([map { $_->{run_id} } @{$_->{runs}}], [$ids->{run}],                "run_list narrowed") for @lists;
    };

    subtest project_stats_zone => sub {
        # The run was added at 2024-01-02 10:00 UTC, which is 23:00 on January 1st at UTC-11 (offset 660).
        my @stats = (
            {type => 'run_list', start_date => '01/02/2024', end_date => '01/02/2024'},
            {type => 'run_list', start_date => '01/02/2024', end_date => '01/02/2024', tz_offset => 660},
            {type => 'run_list', start_date => '01/01/2024', end_date => '01/01/2024', tz_offset => 660},
            {type => 'run_list', start_date => '01/01/2024', end_date => '01/01/2024', tz_offset => '-600'},
        );
        my @got = @{$jsonl->($req->(POST('/project/proj/stats', Content => encode_json(\@stats))), 'zoned stats')};
        is([map { $_->{error} } @got], [(undef) x 4], "no errors");
        is(
            [
                map {
                    [map { $_->{run_id} } @{$_->{runs}}]
                } @got
            ],
            [[$ids->{run}], [], [$ids->{run}], []],
            "days start at midnight in the given zone, UTC without one"
        );

        my @bad = map { {type => 'run_list', start_date => '01/02/2024', end_date => '01/02/2024', tz_offset => $_} } 'x', 1441, [1], '1.5';
        @got = @{$jsonl->($req->(POST('/project/proj/stats', Content => encode_json(\@bad))), 'bad zones')};
        is([map { $_->{error} } @got], [("'tz_offset' must be whole minutes from -1440 to 1440") x 4], "A bad zone offset is refused");
        is([map { $_->{runs} } @got],  [(undef) x 4],                                                  "No runs are listed");
    };

    subtest project_stats_bad_users => sub {
        my @sql;
        my $dbh = $config->orm->connection->dbh;
        local $dbh->{Callbacks} = {
            map {
                ($_ => sub { push @sql => $_[1]; return })
            } qw/prepare prepare_cached do/
        };
        my $stat_sql = sub {
            [grep { m/\b(?:reporting|run_fields)\b/ } @sql]
        };

        my $res = $req->(POST('/project/proj/stats', Content => encode_json([{type => 'run_list', users => [$ids->{alice}]}])));
        is($jsonl->($res, 'good users')->[0]->{error}, undef, "Plain user ids are taken");
        ok(@{$stat_sql->()}, "The statements are seen");

        # Structures in place of user ids would reach where() as SQL operators. {'!=' => ...} would match every run.
        @sql = ();
        my @bad = (
            {type => 'run_list', users => [{'!=' => $OLD}]},
            {type => 'run_list', users => [[$ids->{alice}]]},
            {type => 'run_list', users => [$ids->{alice}, {'!=' => $OLD}], n => 1},
            {type => 'coverage', users => [{'!=' => $OLD}]},
            {type => 'run_list', users => {'!=' => $OLD}},
            {type => 'run_list', users => ['nope']},
        );
        $res = $req->(POST('/project/proj/stats', Content => encode_json(\@bad)));
        my @got = @{$jsonl->($res, 'bad users')};
        is([map { $_->{error} } @got], [("'users' must be a list of user ids") x @bad], "Each stat is refused");
        is([map { $_->{runs} } @got],  [(undef) x @bad],                                "No runs are listed");
        is($stat_sql->(),              [],                                              "No stat query runs");
    };

    subtest user => sub {
        is($get->('/sweeper/1/days')->code, 401, "The sweeper needs a login");

        my $res = $req->(POST('/user', [action => 'login', username => 'alice', password => 'secret']));
        is($res->code, 200, "login");
        like($res->decoded_content, qr/You have been logged in/, "logged in");

        is($get->('/sweeper/1;DROP/days')->code, 400, "The sweeper takes only a whole number");

        $res = $get->('/user');
        my $page = $res->decoded_content;
        like($page, qr{<td>alice\@example\.com</td>\s*<td class="flag">Y</td>\s*<td class="flag">Y</td>}, "The primary email is flagged");
        like($page, qr{<td>other\@example\.com</td>\s*<td class="flag">N</td>\s*<td class="flag">N</td>}, "The other is not");
        like($page, qr{<td>proj</td>},                                                                    "project permission");
        like($page, qr{\Q$ids->{api_key}\E},                                                              "api key");

        $res = $req->(POST('/user', [action => 'Make Primary', email_id => $ids->{email_other}]));
        like($res->decoded_content, qr/Set primary email address/,                                                        "make primary");
        like($res->decoded_content, qr{<td>other\@example\.com</td>\s*<td class="flag">N</td>\s*<td class="flag">Y</td>}, "The other is primary now");

        $res = $req->(POST('/user', [action => 'Disable', api_key_id => $ids->{api_key_id}]));
        like($res->decoded_content, qr/Key status changed/,                                        "key disabled");
        like($res->decoded_content, qr{\Q$ids->{api_key}\E</td>\s*<td class="flag">disabled</td>}, "shown as disabled");
        $req->(POST('/user', [action => 'Enable', api_key_id => $ids->{api_key_id}]));

        $res = $req->(POST('/user', [action => 'Generate Key', key_name => 'new']));
        like($res->decoded_content, qr/Key &#39;new&#39; generated: [0-9a-f-]{36}/, "key generated");

        is($json->($get->("/run/$ids->{run}/parameters"), 'parameters'),       {harness => {jobs => 2}}, "parameters");
        is($json->($get->("/run/$ids->{run}/pin"),        'pin')->{pinned},    1,                        "pinned");
        is($json->($get->("/run/$ids->{run}/pin"),        'unpin')->{pinned},  0,                        "unpinned");
        is($json->($get->("/run/$ids->{run2}/cancel"),    'cancel')->{status}, 'canceled',               "canceled");

        is($json->($get->("/job/field/$ids->{job_field}/delete"), 'delete job field')->{name}, 'jf', "job field delete");
        is($get->("/job/field/$ids->{job_field}")->code,                                       404,  "job field gone");

        is($get->("/coverage/$ids->{run}/delete")->code,             200, "coverage deleted");
        is($jsonl->($get->("/coverage/$ids->{run}"), 'no coverage'), [],  "no coverage left");

        is($json->($get->("/run/$ids->{run}/delete"), 'delete run')->{run_id}, $ids->{run}, "run deleted");
        is($get->("/run/$ids->{run}")->code,                                   404,         "run gone");

        $res = $req->(GET('/user?action=logout'));
        like($res->decoded_content, qr/You have been logged out/, "logout");
    };

    subtest upload => sub {
        my $dir  = tempdir(CLEANUP => 1);
        my $file = "$dir/log.jsonl.gz";
        my $head = encode_json({facet_data => {harness_run => {run_id => '01234567-89ab-7def-8123-456789abcdef'}}}) . "\n";
        gzip(\$head => $file) or die $GzipError;

        my $res = $req->(POST(
            '/upload',
            Content_Type => 'form-data',
            Content      => [action => 'Upload Log', json => 1, project => 'new-proj', api_key => $ids->{api_key}, log_file => [$file]],
        ));
        my $out = $json->($res, 'upload');
        is($out->{run_id}, '01234567-89ab-7def-8123-456789abcdef', "uploaded");
        my $run = $config->orm->find(runs => $out->{run_id});
        is($run->field('status'),                             'pending',      "queued for import");
        is($run->follow_fk('log_files')->only->field('name'), 'log.jsonl.gz', "with its log");
        is($run->follow_fk('projects')->only->field('name'),  'new-proj',     "in a new project");

        $res = $req->(POST('/upload', Content_Type => 'form-data', Content => [action => 'Upload Log', json => 1, project => 'p', api_key => 'nope', log_file => [$file]]));
        is($res->code, 401, "A bad API key is refused");

        # A run an old MySQL install stored, named by the id it showed then.
        $head = encode_json({facet_data => {harness_run => {run_id => $OLD}}}) . "\n";
        gzip(\$head => $file) or die $GzipError;
        $res = $req->(POST('/upload', Content_Type => 'form-data', Content => [action => 'Upload Log', json => 1, project => 'p', api_key => $ids->{api_key}, log_file => [$file]]));
        is($res->code, 409, "A log of a run stored under its old MySQL id is a conflict");

        # Old MySQL installs stored the key's reordered bytes as the value. Only SQLite takes those bytes in a text column.
        if ($set->{family} eq 'SQLite') {
            $config->orm->insert(api_keys => {user_id => $ids->{alice}, name => 'old', value => uuid_legacy_bin($OLD)});
            $head = encode_json({facet_data => {harness_run => {}}}) . "\n";
            gzip(\$head => $file) or die $GzipError;
            $res = $req->(POST('/upload', Content_Type => 'form-data', Content => [action => 'Upload Log', json => 1, project => 'p', api_key => $OLD, log_file => [$file]]));
            ok($json->($res, 'legacy key upload')->{run_id}, "An old API key works");
        }
    };
};

done_testing;

sub load_fixture {
    my ($orm, $set) = @_;
    my %ids;

    require Test2::Harness::UI::ORM::Table::User;
    my $alice = $orm->insert(users => {username => 'alice', realname => 'Alice', Test2::Harness::UI::ORM::Table::User->password_fields('secret')});
    $ids{alice} = $alice->field('user_id');

    my $email = $orm->insert(email => {user_id => $ids{alice}, local => 'alice', domain => 'example.com', verified => 1});
    my $other = $orm->insert(email => {user_id => $ids{alice}, local => 'other', domain => 'example.com', verified => 0});
    $ids{email_other} = $other->field('email_id');
    $orm->insert(primary_email => {user_id => $ids{alice}, email_id => $email->field('email_id')});

    my $key = $alice->gen_api_key('laptop');
    $ids{api_key}    = $key->field('value');
    $ids{api_key_id} = $key->field('api_key_id');

    my $project = $orm->insert(projects => {name => 'proj', owner => $ids{alice}});
    my $pid     = $project->field('project_id');
    $ids{project} = $pid;
    $orm->insert(permissions => {project_id => $pid, user_id => $ids{alice}});

    my $log = $orm->insert(log_files => {name => 'log.jsonl.bz2', data => 'log data'});

    # An old run, stored under the bytes an older MySQL install wrote for $OLD.
    $orm->insert(runs => {run_id => $NOW, user_id => $ids{alice}, project_id => $pid, status => 'complete', added => '2023-06-01 00:00:00'});

    my $run = $orm->insert(
        runs => {
            user_id      => $ids{alice},
            project_id   => $pid,
            status       => 'complete',
            has_coverage => 1,
            log_file_id  => $log->field('log_file_id'),
            parameters   => {harness => {jobs => 2}},
            added        => '2024-01-02 10:00:00',
        }
    );
    $ids{run} = $run->field('run_id');
    my $run_ord = $run->field('run_ord');

    my $run2 = $orm->insert(runs => {user_id => $ids{alice}, project_id => $pid, status => 'running', added => '2024-02-01 00:00:00'});
    $ids{run2} = $run2->field('run_id');

    $orm->insert(run_fields => {run_id => $ids{run}, name => 'coverage', data => {metrics => {files => {tested => 1, total => 2}, subs => {tested => 1, total => 4}}, untested => {files => ['lib/Bar.pm'], subs => {}}}});
    $ids{run_field} = $orm->insert(run_fields => {run_id => $ids{run}, name => 'other', details => 'x'})->field('run_field_id');

    my $tf_a = $orm->insert(test_files => {filename => 't/a.t'})->field('test_file_id');
    my $tf_b = $orm->insert(test_files => {filename => 't/b.t'})->field('test_file_id');

    my $job_a = $orm->insert(
        jobs => {
            job_id => '01234567-89ab-7def-8123-00000000000a', job_try => 0, job_ord => 1, run_id => $ids{run}, test_file_id => $tf_a, status => 'complete',
            fail   => 0, retry => 0, launch => '2024-01-02 10:00:00', start => '2024-01-02 10:00:01', ended => '2024-01-02 10:00:30', duration => 3, pass_count => 1, fail_count => 0,
        }
    );
    my $job_b = $orm->insert(
        jobs => {
            job_id => '01234567-89ab-7def-8123-00000000000b', job_try => 0, job_ord => 2, run_id => $ids{run}, test_file_id => $tf_b, status => 'complete',
            fail   => 1, retry => 0, launch => '2024-01-02 10:00:00', start => '2024-01-02 10:00:01', ended => '2024-01-02 10:00:40', duration => 20, pass_count => 1, fail_count => 1,
        }
    );
    $ids{job_a}    = $job_a->field('job_key');
    $ids{job_b}    = $job_b->field('job_key');
    $ids{job_b_id} = $job_b->field('job_id');

    $ids{job_field} = $orm->insert(job_fields => {job_key => $ids{job_b}, name => 'jf', data => {x => 1}})->field('job_field_id');

    my $ev = sub {
        my ($ord, %f) = @_;
        return $orm->insert(events => {job_key => $ids{job_b}, event_ord => $ord, nested => 0, stamp => '2024-01-02 10:00:10', %f})->field('event_id');
    };
    $ids{event_outer} = $ev->(1, is_subtest => 1, facets => {assert => {pass => 0, details => 'outer'}, parent => {details => 'outer', start_stamp => 1704189600, stop_stamp => 1704189615}});
    $ids{event_inner} = $ev->(2, nested => 1, parent_id => $ids{event_outer}, facets => {assert => {pass => 0, details => 'inner'}});
    $ids{event_deep}  = $ev->(3, nested => 2, parent_id => $ids{event_inner}, orphan => {assert => {pass => 1, details => 'deep'}});
    $ids{event_mid}   = $ev->(4, facets => {assert => {pass => 1, details => 'mid'}}, orphan => {assert => {pass => 1, details => 'mid'}});
    $ids{event_bin}   = $ev->(5, has_binary => 1, facets => {info => [{details => 'pic'}]});

    $ids{binary} = $orm->insert(binaries => {event_id => $ids{event_bin}, filename => 'x.png', is_image => 1, data => "\x00\xffpng"})->field('binary_id');

    $ids{event_a} = $orm->insert(events => {job_key => $ids{job_a}, event_ord => 1, nested => 0, stamp => '2024-01-02 10:00:12', facets => {assert => {pass => 1, details => 'a ok'}}})->field('event_id');

    # A subtest in job_a whose nested events all lead to the same top-level event.
    my $ev_a = sub {
        my ($ord, %f) = @_;
        return $orm->insert(events => {job_key => $ids{job_a}, event_ord => $ord, stamp => '2024-01-02 10:00:13', %f})->field('event_id');
    };
    $ids{event_a_st} = $ev_a->(5, nested => 0, is_subtest => 1, facets => {assert => {pass => 1, details => 'a subtest'}});
    my $a_child = $ev_a->(2, nested => 1, parent_id => $ids{event_a_st}, facets => {assert => {pass => 1, details => 'a child'}});
    $ev_a->(3, nested => 2, parent_id => $a_child,         facets => {assert => {pass => 1, details => 'a deep'}});
    $ev_a->(4, nested => 1, parent_id => $ids{event_a_st}, facets => {assert => {pass => 1, details => 'a child 2'}});

    $orm->insert(job_fields => {job_key => $ids{job_a}, name => $_}) for qw/ja time_total/;

    my %rep = (project_id => $pid, run_id => $ids{run}, user_id => $ids{alice}, run_ord => $run_ord);
    $orm->insert(reporting => {%rep, duration => 40, pass => 0, fail => 1});
    $orm->insert(reporting => {%rep, job_key  => $ids{job_a}, test_file_id => $tf_a, duration => 3,  pass => 1, job_try => 0});
    $orm->insert(reporting => {%rep, job_key  => $ids{job_b}, test_file_id => $tf_b, duration => 20, fail => 1, job_try => 0});
    $orm->insert(reporting => {%rep, job_key  => $ids{job_b}, test_file_id => $tf_b, duration => 15, fail => 1, job_try => 0, subtest => 'outer', event_id => $ids{event_outer}});

    my $sf  = $orm->insert(source_files     => {filename => 'lib/Foo.pm'})->field('source_file_id');
    my $ss  = $orm->insert(source_subs      => {subname  => 'foo'})->field('source_sub_id');
    my $mgr = $orm->insert(coverage_manager => {package  => 'My::Manager'})->field('coverage_manager_id');
    $orm->insert(coverage => {run_id => $ids{run}, test_file_id => $tf_a, source_file_id => $sf, source_sub_id => $ss, coverage_manager_id => $mgr, metadata => ['x']});

    my $host  = $orm->insert(hosts          => {hostname => 'box'})->field('host_id');
    my $batch = $orm->insert(resource_batch => {run_id   => $ids{run}, host_id => $host, stamp => '2024-01-02 10:00:05.1234'});
    $ids{batch} = $batch->field('resource_batch_id');
    $orm->insert(resources => {resource_batch_id => $ids{batch}, batch_ord => 0, module => 'My::Resource', data => [{tables => [{format => ['duration'], rows => [[5]]}]}]});

    # A batch of the old run, stored under the bytes an older MySQL install wrote for $OLD.
    $orm->insert(resource_batch => {resource_batch_id => $NOW, run_id => $NOW, host_id => $host, stamp => '2023-06-01 00:00:05'});
    $orm->insert(resources => {resource_batch_id => $NOW, batch_ord => 0, module => 'Old::Resource', data => []});

    return \%ids;
}
