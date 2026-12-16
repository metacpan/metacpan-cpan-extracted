# Test origin: AI
use Test2::V0;
use lib 't/lib';

use HTTP::Request::Common qw/GET POST/;
use Plack::Test;

use Test2::Harness::Util::JSON qw/decode_json encode_json/;
use Test2::Harness::UI::Test qw/do_for_all_dbs db_config/;

# The run list filters (/poll query parameters) and the values offered for them (/filter/options/:kind).

# Templates come from this checkout's share/, not an installed copy.
$ENV{T2_HARNESS_UI_ENV} = 'dev';

do_for_all_dbs {
    my ($db, $set) = @_;

    my $config = db_config($db);
    require Test2::Harness::UI::ORM;
    Test2::Harness::UI::ORM->build_schema(credentials => {dsn => $config->dbi_dsn, user => $config->dbi_user, pass => $config->dbi_pass});

    my $orm = $config->orm;
    my $ids = load_fixture($orm);

    require Test2::Harness::UI;
    my $test = Plack::Test->create(Test2::Harness::UI->new(config => $config)->to_app);

    my $get  = sub { $test->request(GET($_[0])) };
    my $json = sub {
        my ($res, $name) = @_;
        is($res->code, 200, "$name: 200") or diag($res->decoded_content);
        return decode_json($res->decoded_content);
    };
    my $list = sub {
        my ($query, $name) = @_;
        return $json->($get->("/poll?$query"), $name)->{run};
    };
    my $runs = sub {
        my ($query, $name) = @_;
        return [map { $ids->{name}->{$_->{run_id}} } @{$list->($query, $name)->{items}}];
    };

    subtest pages => sub {
        my $page = sub { $get->($_[0])->decoded_content };
        like($page->('/'),                 qr/<div id="run_filters" data-kind="" data-name="">/,            "the run list has the filter bar");
        like($page->('/view/proj'),        qr/<div id="run_filters" data-kind="project" data-name="proj">/, "a project page names its project");
        like($page->("/view/$ids->{bob}"), qr/<div id="run_filters" data-kind="user" data-name="bob">/,     "a user page by id names its user");
        unlike($page->("/view/$ids->{run}->{r1}"), qr/run_filters/, "a run page has no filter bar");
    };

    subtest selectors => sub {
        is($runs->('',                             'no filter'),    [qw/r5 r4 r3 r2 r1/], "every run");
        is($runs->('user=alice',                   'one user'),     [qw/r5 r3 r1/],       "one user");
        is($runs->('user=alice&user=bob',          'two users'),    [qw/r5 r4 r3 r2 r1/], "either of two users");
        is($runs->('user=nobody',                  'unknown user'), [],                   "an unknown user has no runs");
        is($runs->('project=other',                'project'),      [qw/r4 r3/],          "one project");
        is($runs->('machine=b1.example.com',       'machine'),      [qw/r5 r1/],          "one machine");
        is($runs->('branch=feature/x',             'branch'),       [qw/r2/],             "one branch");
        is($runs->('branch=main&branch=feature/x', 'branches'),     [qw/r5 r2 r1/],       "either of two branches");

        is($runs->('user=alice&project=proj',                                       'user and project'),   [qw/r5 r1/], "user and project");
        is($runs->('user=bob&machine=b1.example.com',                               'no overlap'),         [],          "bob never ran on b1");
        is($runs->('machine=b1.example.com&branch=main',                            'machine and branch'), [qw/r5 r1/], "machine and branch");
        is($runs->('project=proj&machine=b2.example.com&branch=feature/x&user=bob', 'all four'),           [qw/r2/],    "all four selectors");

        # r4 has no sys or git field, and r3 has the values the plugins write when they find nothing.
        is($runs->('machine=b1.example.com&machine=b2.example.com&machine=system%20info', 'any machine'), [qw/r5 r3 r2 r1/], "a run without a sys field matches no machine");
        is($runs->('branch=main&branch=feature/x&branch=HEAD',                            'any branch'),  [qw/r5 r3 r2 r1/], "a run without a git field matches no branch");

        is([map { $ids->{name}->{$_->{run_id}} } @{$json->($get->('/poll/proj?user=bob'),       'project page with a user')->{run}->{items}}], [qw/r2/], "a project page narrowed by user");
        is([map { $ids->{name}->{$_->{run_id}} } @{$json->($get->('/poll/alice?project=other'), 'user page with a project')->{run}->{items}}], [qw/r3/], "a user page narrowed by project");
    };

    # machine_match and branch_match: the whole value, or its start, its end, or any part, ignoring case.
    subtest match => sub {
        is($runs->('machine=b1.example.com&machine_match=exact', 'exact'),          [qw/r5 r1/],          "exact is the default match");
        is($runs->('machine=b1&machine_match=exact',             'exact, part'),    [],                   "exact needs the whole value");
        is($runs->('machine=b1&machine_match=prefix',            'prefix'),         [qw/r5 r1/],          "prefix matches the start");
        is($runs->('machine=B1.EX&machine_match=prefix',         'prefix, case'),   [qw/r5 r1/],          "prefix ignores case");
        is($runs->('machine=example&machine_match=prefix',       'prefix, middle'), [],                   "prefix does not match the middle");
        is($runs->('machine=.Example.com&machine_match=postfix', 'postfix'),        [qw/r5 r2 r1/],       "postfix matches the end, ignoring case");
        is($runs->('machine=b2&machine_match=postfix',           'postfix, short'), [qw/r2/],             "postfix matches the end of the short name");
        is($runs->('machine=2.ex&machine_match=postfix',         'postfix, start'), [],                   "postfix does not match the middle");
        is($runs->('machine=2.EXAMPLE&machine_match=partial',    'partial'),        [qw/r2/],             "partial matches any part, ignoring case");
        is($runs->('machine=b1&machine=b2&machine_match=prefix', 'two prefixes'),   [qw/r5 r2 r1/],       "either of two prefixes");
        is($runs->('machine=b&machine_match=prefix&user=bob',    'with a user'),    [qw/r2/],             "a match with another filter");
        is($runs->('machine_match=partial',                      'no machine'),     [qw/r5 r4 r3 r2 r1/], "a match without a machine filters nothing");

        is($runs->('branch=FEAT&branch_match=prefix', 'branch prefix'),  [qw/r2/],    "branch prefix");
        is($runs->('branch=/x&branch_match=postfix',  'branch postfix'), [qw/r2/],    "branch postfix");
        is($runs->('branch=AI&branch_match=partial',  'branch partial'), [qw/r5 r1/], "branch partial");

        # r3 has the values the plugins write when they find nothing, and every run has an 'other' field of b1.example.com.
        is($runs->('machine=info&machine_match=postfix', 'system info'), [], "a match never finds 'system info'");
        is($runs->('branch=EAD&branch_match=partial',    'HEAD'),        [], "a match never finds HEAD");

        is($runs->('machine=%25&machine_match=partial',           '%'),     [], "% matches only itself");
        is($runs->('machine=b_&machine_match=prefix',             '_'),     [], "_ matches only itself");
        is($runs->("machine=b1'%20OR%201=1&machine_match=prefix", 'quote'), [], "the text is bound, never SQL");
    };

    subtest dates => sub {
        is($runs->('from=2024-01-03',               'from alone'),  [qw/r5 r4/],    "from alone");
        is($runs->('to=2024-01-02',                 'to alone'),    [qw/r3 r2 r1/], "to alone, the end day included");
        is($runs->('from=2024-01-02&to=2024-01-02', 'one UTC day'), [qw/r3 r2/],    "one UTC day");

        # In a zone 8 hours behind UTC, r2 is 2024-01-01 19:00, r4 is 2024-01-03 04:00, and r5 is 2024-01-03 17:00.
        is($runs->('from=2024-01-02&to=2024-01-02&tz_offset=480', 'one day 8 hours behind'), [qw/r3/],             "one day in a zone behind UTC");
        is($runs->('to=2024-01-03',                               'to in UTC'),              [qw/r4 r3 r2 r1/],    "r5 is on the next UTC day");
        is($runs->('to=2024-01-03&tz_offset=480',                 'to 8 hours behind'),      [qw/r5 r4 r3 r2 r1/], "the end day is whole in the viewer's zone");

        # r3 is 2024-01-03 05:00 in a zone 9 hours ahead of UTC.
        is($runs->('to=2024-01-02&tz_offset=-540',   'to 9 hours ahead'),   [qw/r2 r1/],    "the end day ends at the viewer's midnight");
        is($runs->('from=2024-01-03&tz_offset=-540', 'from 9 hours ahead'), [qw/r5 r4 r3/], "the start day starts at the viewer's midnight");

        is($runs->('from=2024-02-01',               'after every run'),  [],          "nothing after the last run");
        is($runs->('to=2023-12-31',                 'before every run'), [],          "nothing before the first run");
        is($runs->('from=2024-01-03&to=2024-01-02', 'from after to'),    [],          "an empty range");
        is($runs->('from=2024-01-02&user=alice',    'date and user'),    [qw/r5 r3/], "a date and a user");
    };

    subtest paging => sub {
        my $page = $list->('user=alice&count=1', 'newest page');
        is([map { $ids->{name}->{$_->{run_id}} } @{$page->{items}}], ['r5'], "the newest of alice's runs");
        is([@{$page}{qw/more newer/}],                               [1, 0], "older runs, nothing newer");

        my $ord = $page->{items}->[0]->{run_ord};
        $page = $list->("user=alice&count=1&before=$ord", 'older page');
        is([map { $ids->{name}->{$_->{run_id}} } @{$page->{items}}], ['r3'], "the next of alice's runs, skipping bob's");
        is([@{$page}{qw/more newer/}],                               [1, 1], "older and newer runs");

        $page = $list->("user=alice&count=1&after=$ids->{ord}->{r1}", 'newer page');
        is([map { $ids->{name}->{$_->{run_id}} } @{$page->{items}}], ['r3'], "the page just newer than r1, skipping bob's");
        is([@{$page}{qw/more newer/}],                               [1, 1], "older and newer runs");

        $page = $list->("from=2024-01-02&to=2024-01-03&count=1&before=$ids->{ord}->{r4}", 'dated page');
        is([map { $ids->{name}->{$_->{run_id}} } @{$page->{items}}], ['r3'], "a page inside the date range");
        is([@{$page}{qw/more newer/}],                               [1, 1], "older and newer runs in the range");

        $page = $list->("from=2024-01-02&to=2024-01-03&before=$ids->{ord}->{r2}", 'past the range');
        is([@{$page}{qw/items more newer/}], [[], 0, 1], "nothing older than the range");
    };

    subtest pinned => sub {
        $orm->handle('runs')->where({run_id => [@{$ids->{run}}{qw/r2 r5/}]})->update({pinned => 1});

        is($runs->('pinned=yes',            'pinned'),             [qw/r5 r2/],          "pinned runs only");
        is($runs->('pinned=no',             'not pinned'),         [qw/r4 r3 r1/],       "runs not pinned only");
        is($runs->('',                      'either'),             [qw/r5 r4 r3 r2 r1/], "both without the filter");
        is($runs->('pinned=yes&user=alice', 'pinned and a user'),  [qw/r5/],             "pinned with a user");
        is($runs->('pinned=no&branch=main', 'not pinned, branch'), [qw/r1/],             "not pinned with a branch");

        my $page = $list->('pinned=yes&count=1', 'a page of pinned runs');
        is([map { $ids->{name}->{$_->{run_id}} } @{$page->{items}}], ['r5'], "the newest pinned run");
        is([@{$page}{qw/more newer/}],                               [1, 0], "an older pinned run");
        $page = $list->("pinned=yes&count=1&before=$ids->{ord}->{r5}", 'the next pinned page');
        is([map { $ids->{name}->{$_->{run_id}} } @{$page->{items}}], ['r2'], "the next pinned run, skipping r4 and r3");
        is([@{$page}{qw/more newer/}],                               [0, 1], "nothing older, newer runs");

        my $since  = $list->('pinned=yes', 'first poll of pinned runs')->{since};
        my $pinned = $orm->insert(runs => {user_id => $ids->{bob}, project_id => $ids->{proj}, status => 'complete', added => '2024-01-05 00:00:00', pinned => 1})->field('run_id');
        my $plain  = $orm->insert(runs => {user_id => $ids->{bob}, project_id => $ids->{proj}, status => 'complete', added => '2024-01-05 00:00:00'})->field('run_id');
        my $res    = $test->request(POST('/poll?pinned=yes', Content_Type => 'application/json', Content => encode_json({run => {since => $since}})));
        is([map { $_->{run_id} } @{$json->($res, 'later poll of pinned runs')->{run}->{items}}], [$pinned], "only the new pinned run");

        $orm->handle('runs')->where({run_id => [$pinned, $plain]})->delete;
        $orm->handle('runs')->where({run_id => [@{$ids->{run}}{qw/r2 r5/}]})->update({pinned => 0});
    };

    subtest polling => sub {
        my $poll = sub {
            my ($query, $since, $name) = @_;
            my $res = $test->request(POST("/poll?$query", Content_Type => 'application/json', Content => encode_json({run => {since => $since}})));
            return [map { $_->{run_id} } @{$json->($res, $name)->{run}->{items}}];
        };

        my $bob_since = $list->('user=bob',      'first poll by user')->{since};
        my $to_since  = $list->('to=2024-01-04', 'first poll by date')->{since};

        my $alices = $orm->insert(runs => {user_id => $ids->{alice}, project_id => $ids->{proj}, status => 'complete', added => '2024-01-05 00:00:00'})->field('run_id');
        my $bobs   = $orm->insert(runs => {user_id => $ids->{bob},   project_id => $ids->{proj}, status => 'complete', added => '2024-01-05 00:00:00'})->field('run_id');

        is($poll->('user=bob',      $bob_since, 'later poll by user'), [$bobs], "only the new run that matches the filter");
        is($poll->('to=2024-01-04', $to_since,  'later poll by date'), [],      "new runs after the range never match");

        $orm->handle('runs')->where({run_id => [$alices, $bobs]})->delete;
    };

    # A run's git field can be written after a newer run that matches was shown.
    subtest late_field => sub {
        my $poll = sub {
            my ($set, $name) = @_;
            my $res = $test->request(POST('/poll?branch=late', Content_Type => 'application/json', Content => encode_json({run => $set})));
            return $json->($res, $name)->{run};
        };
        my $ids_of = sub {
            [map { $_->{run_id} } @{$_[0]}]
        };

        my $older = $orm->insert(runs => {user_id => $ids->{alice}, project_id => $ids->{proj}, status => 'complete', added => '2024-01-05 00:00:00'})->field('run_id');
        my $newer = $orm->insert(runs => {user_id => $ids->{alice}, project_id => $ids->{proj}, status => 'complete', added => '2024-01-05 00:01:00'})->field('run_id');
        $orm->insert(run_fields => {run_id => $newer, name => 'git', raw => 'late', details => 'late'});

        my $set = $poll->({}, 'first poll');
        is($ids_of->($set->{items}), [$newer], "only the newer run matches at first");
        is([keys %{$set->{track}}],  [$newer], "the shown run is tracked although complete");

        $orm->insert(run_fields => {run_id => $older, name => 'git', raw => 'late', details => 'late'});

        $set = $poll->({since => $set->{since}, track => $set->{track}}, 'poll after the field arrives');
        is($ids_of->($set->{items}),   [],       "no new runs");
        is($ids_of->($set->{changed}), [$older], "the older run is sent once its field arrives, and the newer one is not sent again");

        $set = $poll->({since => $set->{since}, track => $set->{track}}, 'next poll');
        is([@{$set}{qw/items changed/}], [[], []], "nothing is sent again");

        my $done = $orm->insert(runs => {user_id => $ids->{alice}, project_id => $ids->{proj}, status => 'complete', added => '2024-01-05 00:02:00'})->field('run_id');
        $orm->insert(run_fields => {run_id => $done, name => 'git', raw => 'late', details => 'late'});

        $set = $poll->({since => $set->{since}, track => $set->{track}}, 'poll with a new finished run');
        is($ids_of->($set->{items}), [$done], "a new run that is already finished is sent");

        $set = $poll->({since => $set->{since}, track => $set->{track}}, 'poll after the finished run');
        is([@{$set}{qw/items changed/}], [[], []], "and is not sent again");

        is($list->('user=bob', 'no machine or branch')->{track}, {}, "without a machine or branch filter, finished runs are not tracked");

        $orm->handle('run_fields')->where({run_id => [$older, $newer, $done]})->delete;
        $orm->handle('runs')->where({run_id => [$older, $newer, $done]})->delete;
    };

    # The recheck goes no deeper than the page, or a poll would send the runs below it as changed.
    subtest recheck_depth => sub {
        for my $query ('machine=b&machine_match=prefix&count=1', 'branch=main&count=1') {
            my $first = $list->($query, "first poll of $query");
            is(scalar(@{$first->{items}}), 1, "$query: a page of one");
            my $res = $test->request(POST("/poll?$query", Content_Type => 'application/json', Content => encode_json({run => {since => $first->{since}, track => $first->{track}}})));
            is([@{$json->($res, "next poll of $query")->{run}}{qw/items changed/}], [[], []], "$query: the next poll sends no run below the page");
        }
    };

    # A page of 250 keeps the 50-run recheck of a machine or branch filter.
    subtest large_page => sub {
        my $poll = sub {
            my ($set, $name) = @_;
            my $res = $test->request(POST('/poll?branch=big&count=250', Content_Type => 'application/json', Content => encode_json({run => $set})));
            return $json->($res, $name)->{run};
        };
        my $add = sub {
            my $run_id = $orm->insert(runs => {user_id => $ids->{alice}, project_id => $ids->{proj}, status => 'complete', added => '2024-01-06 00:00:00'})->field('run_id');
            $orm->insert(run_fields => {run_id => $run_id, name => 'git', raw => 'big', details => 'big'});
            return $run_id;
        };

        my @runs = reverse map { $add->() } 1 .. 60;
        my $set  = $poll->({}, 'a page of 250');
        is([map { $_->{run_id} } @{$set->{items}}], \@runs,                "every matching run");
        is([sort keys %{$set->{track}}],            [sort @runs[0 .. 49]], "the newest 50 are tracked");

        my $new = $add->();
        $set = $poll->({since => $set->{since}, track => $set->{track}}, 'a poll of the page of 250');
        is([map { $_->{run_id} } @{$set->{items}}], [$new], "the new run");
        is($set->{changed},                         [],     "nothing changed");

        $orm->handle('run_fields')->where({run_id => [@runs, $new]})->delete;
        $orm->handle('runs')->where({run_id => [@runs, $new]})->delete;
    };

    subtest options => sub {
        my $opts = sub { $json->($get->("/filter/options/$_[0]"), "options $_[0]") };

        is($opts->('user'),    [{value => 'alice',          label => 'alice'}, {value => 'bob',            label => 'bob'}],       "users of the newest runs, newest first");
        is($opts->('project'), [{value => 'proj',           label => 'proj'},  {value => 'other',          label => 'other'}],     "projects of the newest runs, newest first");
        is($opts->('machine'), [{value => 'b1.example.com', label => 'b1'},    {value => 'b2.example.com', label => 'b2'}],        "machines, without 'system info'");
        is($opts->('branch'),  [{value => 'main',           label => 'main'},  {value => 'feature/x',      label => 'feature/x'}], "branches, without HEAD");

        is($opts->('user?q=LI'),         [{value => 'alice', label => 'alice'}],                                                   "users match anywhere, ignoring case");
        is($opts->('project?q=th'),      [{value => 'other', label => 'other'}],                                                   "projects match anywhere");
        is($opts->('machine?q=b'),       [{value => 'b1.example.com', label => 'b1'}, {value => 'b2.example.com', label => 'b2'}], "machines match at the start, in order");
        is($opts->('machine?q=example'), [],                                                                                       "machines do not match in the middle");
        is($opts->('machine?q=sys'),     [],                                                                                       "'system info' is never offered");
        is($opts->('branch?q=feat'),     [{value => 'feature/x', label => 'feature/x'}],                                           "branches match at the start");
        is($opts->('branch?q=HEAD'),     [],                                                                                       "HEAD is never offered");

        is($opts->('user?q=%25'),   [], "% is not a wildcard");
        is($opts->('user?q=_'),     [], "_ is not a wildcard");
        is($opts->('branch?q=%25'), [], "% is not a wildcard at the start");
    };

    # The Git plugin writes the commit's sha as the branch when it finds no branch name.
    subtest shas => sub {
        my @shas = ((map { sprintf('f%039x', $_) } 1 .. 24), 'a' x 64);
        my @runs;
        for my $sha (@shas) {
            my $id = $orm->insert(runs => {user_id => $ids->{bob}, project_id => $ids->{proj}, status => 'complete', added => '2024-01-06 00:00:00'})->field('run_id');
            $orm->insert(run_fields => {run_id => $id, name => 'git', raw => $sha, details => substr($sha, 0, 16)});
            push @runs => $id;
        }

        my $opts = sub { $json->($get->("/filter/options/$_[0]"), "options $_[0]") };
        is($opts->('branch'),       [{value => 'main',      label => 'main'}, {value => 'feature/x', label => 'feature/x'}], "shas are not offered from the newest runs");
        is($opts->('branch?q=f'),   [{value => 'feature/x', label => 'feature/x'}],                                          "a search skips more shas than its limit to find a name");
        is($opts->('branch?q=aaa'), [], "a 64 digit sha is not offered");

        is([map { $_->{run_id} } @{$list->("branch=$shas[0]", 'filter by a sha')->{items}}], [$runs[0]], "the run list still filters on a sha");

        $orm->handle('run_fields')->where({run_id => \@runs})->delete;
        $orm->handle('runs')->where({run_id => \@runs})->delete;
    };

    # An exact match is offered first, even when more than 20 names contain the text.
    subtest exact_first => sub {
        my @users = map { $orm->insert(users => {username => "abob$_"})->field('user_id') } 1 .. 25;
        push @users => $orm->insert(users => {username => 'bob2'})->field('user_id');

        my $opts = $json->($get->('/filter/options/user?q=BOB'), 'options for BOB');
        is($opts->[0],     {value => 'bob', label => 'bob'}, "the exact name comes first, ignoring case");
        is(scalar(@$opts), 20,                               "still at most 20 offers");

        my @runs;
        for my $i (1 .. 25) {
            my $id = $orm->insert(runs => {user_id => $ids->{bob}, project_id => $ids->{proj}, status => 'complete', added => '2024-01-07 00:00:00'})->field('run_id');
            $orm->insert(run_fields => {run_id => $id, name => 'git', raw => "MAIN$i", details => "MAIN$i"});
            push @runs => $id;
        }

        # Where LIKE ignores case, MAIN1 to MAIN25 match too, and sort before main in byte order.
        is($json->($get->('/filter/options/branch?q=main'), 'options for main')->[0], {value => 'main', label => 'main'}, "an exact branch comes first");

        $orm->handle('run_fields')->where({run_id => \@runs})->delete;
        $orm->handle('runs')->where({run_id => \@runs})->delete;
        $orm->handle('users')->where({user_id => \@users})->delete;
    };

    subtest bad_input => sub {
        is($get->('/filter/options/nope')->code,                  400, "unknown kind");
        is($get->('/filter/options/user?q=' . ('x' x 256))->code, 400, "q too long");
        is($get->('/poll?user=')->code,                           400, "empty user");
        is($get->('/poll?project=' . ('x' x 256))->code,          400, "project too long");
        is($get->('/poll?from=2024-1-2')->code,                   400, "date not YYYY-MM-DD");
        is($get->('/poll?to=2024-02-30')->code,                   400, "a day that does not exist");
        is($get->('/poll?to=9999-12-31')->code,                   400, "the year 9999");
        is($get->('/poll?from=0999-12-31')->code,                 400, "a year before 1000");
        is($get->('/poll?from=x')->code,                          400, "from is not a date");
        is($get->('/poll?from=2024-01-02&tz_offset=1441')->code,  400, "zone offset out of range");
        is($get->('/poll?from=2024-01-02&tz_offset=1.5')->code,   400, "zone offset not whole minutes");
        is($get->('/poll?pinned=1')->code,                        400, "pinned not yes or no");
        is($get->('/poll?pinned=')->code,                         400, "empty pinned");
        is($get->('/poll?machine=b1&machine_match=regex')->code,  400, "an unknown machine match");
        is($get->('/poll?branch_match=')->code,                   400, "an empty branch match");
    };
};

done_testing;

# Five runs a day or so apart, by two users in two projects. r4 has no run fields. The Git plugin cuts long branch
# names short in details, as this does to feature/x.
sub load_fixture {
    my ($orm) = @_;
    my %ids;

    $ids{alice} = $orm->insert(users    => {username => 'alice'})->field('user_id');
    $ids{bob}   = $orm->insert(users    => {username => 'bob'})->field('user_id');
    $ids{proj}  = $orm->insert(projects => {name     => 'proj'})->field('project_id');
    $ids{other} = $orm->insert(projects => {name     => 'other'})->field('project_id');

    my @runs = (
        [r1 => 'alice', 'proj',  '2024-01-01 10:00:00', ['b1.example.com', 'b1'],  'main'],
        [r2 => 'bob',   'proj',  '2024-01-02 03:00:00', ['b2.example.com', 'b2'],  'feature/x'],
        [r3 => 'alice', 'other', '2024-01-02 20:00:00', ['system info',    'sys'], 'HEAD'],
        [r4 => 'bob',   'other', '2024-01-03 12:00:00'],
        [r5 => 'alice', 'proj',  '2024-01-04 01:00:00', ['b1.example.com', 'b1'], 'main'],
    );

    for my $spec (@runs) {
        my ($name, $user, $project, $added, $sys, $git) = @$spec;
        my $run = $orm->insert(runs => {user_id => $ids{$user}, project_id => $ids{$project}, status => 'complete', added => $added});
        my $id  = $run->field('run_id');
        $ids{name}->{$id}  = $name;
        $ids{run}->{$name} = $id;
        $ids{ord}->{$name} = $run->field('run_ord');

        $orm->insert(run_fields => {run_id => $id, name => 'sys',   raw => $sys->[0], details => $sys->[1]}) if $sys;
        $orm->insert(run_fields => {run_id => $id, name => 'git',   raw => $git, details => substr($git, 0, 8)}) if $git;
        $orm->insert(run_fields => {run_id => $id, name => 'other', raw => 'b1.example.com', details => 'x'});
    }

    return \%ids;
}
