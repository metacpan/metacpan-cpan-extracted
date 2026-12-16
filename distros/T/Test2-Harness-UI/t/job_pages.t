# Test origin: AI
use Test2::V0;
use lib 't/lib';

use HTTP::Request::Common qw/POST/;
use Plack::Test;

use Test2::Util::UUID qw/gen_uuid/;
use Test2::Harness::Util::JSON qw/decode_json encode_json/;
use Test2::Harness::UI::Test qw/do_for_all_dbs db_config/;

# A run view's jobs come 500 at a time when it opens, and the browser asks for the next page at once.

do_for_all_dbs {
    my ($db) = @_;

    my $config = db_config($db);
    require Test2::Harness::UI::ORM;
    Test2::Harness::UI::ORM->build_schema(credentials => {dsn => $config->dbi_dsn, user => $config->dbi_user, pass => $config->dbi_pass});
    my $orm = $config->orm;

    require Test2::Harness::UI;
    require Test2::Harness::UI::ORM::Table::Job;
    require Test2::Harness::UI::ORM::Table::User;
    my $test = Plack::Test->create(Test2::Harness::UI->new(config => $config)->to_app);

    my $user    = $orm->insert(users    => {username => 'alice', Test2::Harness::UI::ORM::Table::User->password_fields('secret')})->field('user_id');
    my $project = $orm->insert(projects => {name     => 'proj',  owner => $user})->field('project_id');

    my $new_run = sub {
        my ($status) = @_;
        return $orm->insert(runs => {user_id => $user, project_id => $project, status => $status, added => '2024-01-02 10:00:00'})->field('run_id');
    };

    # Adds jobs with job_ord $from to $to. $status picks each one's status from its job_ord. A finished job fails if its
    # job_ord is a multiple of 10, and an unfinished one has no fail yet (NULL), as the importer writes them.
    my $add_jobs = sub {
        my ($run, $from, $to, $status) = @_;
        my @jobs = map {
            my $st = $status->($_);
            {job_key => gen_uuid(), job_id => gen_uuid(), job_ord => $_, run_id => $run, status => $st, fail => ($st =~ m/^(?:pending|running)$/ ? undef : $_ % 10 ? 0 : 1), name => "job $_"}
        } $from .. $to;
        $orm->handle('jobs')->insert_many(\@jobs);
    };

    # Returns the job list's order, read in one query.
    my $all = sub {
        my ($run) = @_;
        return [map { lc $_->field('job_key') } $orm->handle('jobs')->where({run_id => $run})->order_by(Test2::Harness::UI::ORM::Table::Job->list_order)->all];
    };

    my $poll = sub {
        my ($run, $cursor, $name) = @_;
        my $res = $test->request(POST("/poll/$run", Content_Type => 'application/json', Content => encode_json($cursor // {})));
        is($res->code, 200, "$name: 200") or diag($res->decoded_content);
        return decode_json($res->decoded_content);
    };
    my $keys = sub {
        [map { lc $_->{job_key} } @{$_[0]->{job}->{items}}]
    };
    my $next = sub {
        {job => {map { ($_ => $_[0]->{job}->{$_}) } qw/since track offset/}}
    };

    # Loads the run's jobs as the browser does, page after page. Returns every page.
    my $load = sub {
        my ($run, $name) = @_;
        my @pages = ($poll->($run, undef, "$name, page 1"));
        push @pages => $poll->($run, $next->($pages[-1]), "$name, page " . (@pages + 1)) while $pages[-1]->{job}->{more} && @pages < 10;
        return @pages;
    };

    subtest finished_run => sub {
        my $run = $new_run->('complete');
        $add_jobs->($run, 1, 2350, sub { $_[0] % 97 ? $_[0] % 50 ? 'complete' : 'broken' : 'canceled' });

        my @pages = $load->($run, 'nightly');
        is([map { scalar @{$keys->($_)} } @pages],       [500, 500, 500, 500, 350], "2350 jobs come in 5 pages");
        is([map { $_->{job}->{more} } @pages],           [1,   1,   1,   1,   0],   "more is set on all but the last");
        is([map { $_->{job}->{offset} } @pages[0 .. 3]], [500, 1000, 1500, 2000], "each page names the offset of the next");
        ok(!exists $pages[-1]->{job}->{offset}, "the last page has no offset");
        is([map { @{$keys->($_)} } @pages],             $all->($run), "every job once, in the job list's order");
        is([map { $_->{job}->{since} } @pages],         [(2350) x 5], "since is the newest job's job_ord");
        is([map { $_->{job}->{track} } @pages],         [({}) x 5],   "nothing of a finished run is tracked");
        is($pages[-1]->{unfinished},                    0,            "the run view stops after the last page");
        is(lc $pages[0]->{run}->{items}->[0]->{run_id}, lc $run,      "the first page has the run");

        my @fail = map { $_->{fail} ? 1 : 0 } map { @{$_->{job}->{items}} } @pages;
        is([@fail[0 .. 234]],                  [(1) x 235], "the 235 failed jobs come first, on page 1");
        is((grep { $_ } @fail[235 .. $#fail]), 0,           "and no failed job after them");
    };

    subtest page_size => sub {
        for my $count (499, 500, 501, 1000, 1001) {
            my $run = $new_run->('complete');
            $add_jobs->($run, 1, $count, sub { 'complete' });
            my @pages = $load->($run, "$count jobs");
            my $want  = [($count > 500 ? 500 : $count), ($count > 1000 ? (500, $count - 1000) : $count > 500 ? ($count - 500) : ())];
            is([map { scalar @{$keys->($_)} } @pages], $want,        "$count jobs: pages of 500 at most");
            is([map { @{$keys->($_)} } @pages],        $all->($run), "$count jobs: every job once");
        }

        my $run   = $new_run->('running');
        my $empty = $poll->($run, undef, 'no jobs');
        is([@{$empty->{job}}{qw/items more since/}], [[], 0, 0], "a run without jobs has one empty page");
    };

    subtest running_run => sub {
        my $run = $new_run->('running');
        $add_jobs->($run, 1, 600, sub { $_[0] <= 300 ? 'complete' : 'pending' });
        my %key = map { ($_->field('job_ord') => lc $_->field('job_key')) } $orm->handle('jobs')->where({run_id => $run})->fields([qw/job_key job_ord/])->all;

        my $first = $poll->($run, undef, 'page 1');
        is([@{$first->{job}}{qw/more offset since/}], [1, 500, 600],                                                                                         "the first of two pages");
        is($keys->($first),                           [@key{(map { $_ * 10 } reverse(1 .. 30)), (grep { $_ % 10 } reverse(1 .. 300)), reverse(401 .. 600)}], "failed jobs first, then the other finished ones, then the newest pending ones");

        # Between the pages a pending job of page 2 finishes, which moves it onto page 1, and a job is added.
        $orm->handle('jobs')->where({job_key => $key{350}})->update({status => 'complete'});
        my $late = lc gen_uuid();
        $orm->insert(jobs => {job_key => $late, job_id => gen_uuid(), job_ord => 601, run_id => $run, status => 'pending', name => 'job 601'});

        my $second = $poll->($run, $next->($first), 'page 2');
        is($second->{job}->{more}, 0, "the last page");
        ok(!(grep { $_ eq $key{350} } @{$keys->($second)}), "the finished job moved off the page");
        is($keys->($second)->[-1],                                  $late,                                      "the last page ends with the added job");
        is([map { lc $_->{job_key} } @{$second->{job}->{changed}}], [$key{350}],                                "and sends the job that moved");
        is($second->{job}->{since},                                 601,                                        "since covers the added job");
        is([sort keys %{$second->{job}->{track}}],                  [sort $late, @key{301 .. 349, 351 .. 600}], "every pending job is tracked");

        my $poll1 = $poll->($run, $next->($second), 'first poll after the pages');
        is([@{$poll1->{job}}{qw/items changed/}], [[], []], "nothing is sent twice");
        ok(!exists $poll1->{job}->{more}, "a later poll is not paged");

        my $poll2 = $poll->($run, $next->($poll1), 'a later poll');
        is([@{$poll2->{job}}{qw/items changed/}], [[], []], "nothing new or changed");

        $orm->handle('jobs')->where({job_key => $key{600}})->update({status => 'running'});
        my $poll3 = $poll->($run, $next->($poll2), 'a poll after a change');
        is([map { lc $_->{job_key} } @{$poll3->{job}->{changed}}], [$key{600}], "only the job that changed");
        is($poll3->{job}->{items},                                 [],          "and nothing new");
    };

    # Every job reaches the browser in its final state, whatever happens between the pages.
    my $final = sub {
        my (@pages) = @_;
        my %seen;
        for my $page (@pages) {
            $seen{lc $_->{job_key}} = $_->{status} for @{$page->{job}->{items}}, @{$page->{job}->{changed}};
        }
        return \%seen;
    };

    # A job's fail only ever becomes true, which moves it up the order, onto a page already sent if it was not sent yet.
    subtest jobs_fail_between_pages => sub {
        my $run = $new_run->('running');
        $add_jobs->($run, 1, 600, sub { $_[0] <= 300 ? 'complete' : 'pending' });
        my %key = map { ($_->field('job_ord') => lc $_->field('job_key')) } $orm->handle('jobs')->where({run_id => $run})->fields([qw/job_key job_ord/])->all;

        my $first = $poll->($run, undef, 'page 1');
        is($first->{job}->{more}, 1, "two pages");

        # 350 is on page 2 and 450 was sent on page 1. 360 fails while it runs.
        $orm->handle('jobs')->where({job_key => [$key{350}, $key{450}]})->update({status => 'complete', fail => 1});
        $orm->handle('jobs')->where({job_key => $key{360}})->update({status => 'running', fail => 1});
        my $second = $poll->($run, $next->($first), 'page 2');
        is($second->{job}->{more}, 0, "the last page");

        my %want = map { (lc $_->field('job_key') => join '/' => $_->field('status'), $_->field('fail') ? 1 : 0) } $orm->handle('jobs')->where({run_id => $run})->fields([qw/job_key status fail/])->all;
        my %got;
        for my $page ($first, $second) {
            $got{lc $_->{job_key}} = join '/' => $_->{status}, $_->{fail} ? 1 : 0 for @{$page->{job}->{items}}, @{$page->{job}->{changed}};
        }
        is(\%got,                       \%want,                                    "every job reaches the browser in its final state");
        is([@got{@key{350, 450, 360}}], ['complete/1', 'complete/1', 'running/1'], "the jobs that failed are shown failed");
    };

    # The first page reads the unfinished jobs and the page's jobs in two statements. A job that finishes right after
    # the page's jobs were read must still reach the browser.
    subtest job_finishes_during_the_first_page => sub {
        my $run = $new_run->('running');
        $add_jobs->($run, 1, 600, sub { $_[0] <= 300 ? 'complete' : 'pending' });
        my %key = map { ($_->field('job_ord') => lc $_->field('job_key')) } $orm->handle('jobs')->where({run_id => $run})->fields([qw/job_key job_ord/])->all;

        # Job 350 is pending on page 2. It finishes as soon as page 1's 501 jobs are read.
        my $done = 0;
        my $mock = mock 'DBIx::QuickORM::Handle' => (
            around => [
                all => sub {
                    my $orig = shift;
                    my @rows = $orig->(@_);
                    if (!$done && @rows == 501) {
                        $done = 1;
                        $orm->handle('jobs')->where({job_key => $key{350}})->update({status => 'complete', fail => 0});
                    }
                    return @rows;
                },
            ],
        );
        my @pages = $load->($run, 'a job finishes');
        undef $mock;

        ok($done, "the job finished right after page 1's jobs were read");
        my $seen = $final->(@pages);
        is(scalar(keys %$seen), 600,        "every job reaches the browser");
        is($seen->{$key{350}},  'complete', "the job that finished is sent finished");
    };

    subtest run_completes_between_pages => sub {
        my $run = $new_run->('running');
        $add_jobs->($run, 1, 600, sub { $_[0] <= 300 ? 'complete' : 'pending' });

        my $first = $poll->($run, undef, 'page 1');
        $orm->handle('jobs')->where({run_id => $run})->update({status => 'complete'});
        $orm->handle('runs')->where({run_id => $run})->update({status => 'complete'});
        my $second = $poll->($run, $next->($first), 'page 2');

        my $seen = $final->($first, $second);
        is(scalar(keys %$seen),                       600, "every job is sent");
        is([grep { $_ ne 'complete' } values %$seen], [],  "each in its final state");
        is($second->{job}->{track},                   {},  "nothing is tracked");
        is($second->{unfinished},                     0,   "and polling stops");
    };

    subtest run_completes_mid_paging => sub {
        my $run = $new_run->('running');
        $add_jobs->($run, 1, 1200, sub { $_[0] % 3 ? 'pending' : 'running' });

        my @pages = ($poll->($run, undef, 'page 1'));

        # The run completes before page 2, so pages 2 and 3 are the middle and last pages of a complete run.
        $add_jobs->($run, 1201, 1210, sub { 'pending' });
        $orm->handle('jobs')->where({run_id => $run})->update({status => 'complete'});
        $orm->handle('runs')->where({run_id => $run})->update({status => 'complete'});
        push @pages => $poll->($run, $next->($pages[-1]), 'page 2');
        push @pages => $poll->($run, $next->($pages[-1]), 'page 3');

        is([map { $_->{job}->{more} } @pages], [1, 1, 0], "three pages");
        my $seen = $final->(@pages);
        is(scalar(keys %$seen),                       1210, "every job is sent, those added while paging too");
        is([grep { $_ ne 'complete' } values %$seen], [],   "each in its final state");
        is($pages[-1]->{job}->{track},                {},   "nothing is tracked");
        is($pages[-1]->{unfinished},                  0,    "and polling stops");
    };

    subtest bad_offset => sub {
        my $run = $new_run->('complete');
        my $res = $test->request(POST("/poll/$run", Content_Type => 'application/json', Content => '{"job":{"offset":"x"}}'));
        is($res->code, 400, "offset must be a whole number");
    };
};

done_testing;
