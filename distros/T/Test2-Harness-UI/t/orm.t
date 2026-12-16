# Test origin: AI
use Test2::V0;
use lib 't/lib';

use Test2::Harness::UI::Test qw/do_for_all_dbs db_config/;
use Test2::Util::UUID qw/gen_uuid/;

my $UUID = qr/^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

do_for_all_dbs {
    my ($db) = @_;

    my $config = db_config($db);
    require Test2::Harness::UI::ORM;
    Test2::Harness::UI::ORM->build_schema(credentials => {dsn => $config->dbi_dsn, user => $config->dbi_user, pass => $config->dbi_pass});

    my $orm = $config->orm;
    isa_ok($orm, ['Test2::Harness::UI::ORM'], "The config opens the ORM");
    is(
        [sort keys %{$orm->db_map->tables}],
        [
            sort qw{
        api_keys binaries coverage coverage_exports coverage_manager email email_verification_codes events hosts job_fields jobs log_files
        permissions primary_email projects reporting resource_batch resources run_fields runs session_hosts sessions
        source_files source_subs sweeps test_files users
    },
        ],
        "Every table was built"
    );

    require Test2::Harness::UI::ORM::Table::User;
    my $user = $orm->insert(users => {username => 'Bob', Test2::Harness::UI::ORM::Table::User->password_fields('pw')});
    isa_ok($user, ['Test2::Harness::UI::ORM::Table::User'], "Users get their row class");
    like($user->field('user_id'), $UUID, "An omitted UUID key is a new v7 id");
    is($user->field('role'), 'user', "role defaults to 'user'");
    ok($user->verify_password('pw'),    "verify_password() accepts the right password");
    ok(!$user->verify_password('nope'), "and rejects a wrong one");
    is($orm->handle('users')->where({username => 'bob'})->first->field('user_id'), $user->field('user_id'), "User names match in any case");

    my $key = $user->gen_api_key('laptop');
    is(length($key->field('value')), 36,       "An API key value is a 36 character UUID");
    is($key->field('status'),        'active', "and active");

    my $project = $orm->insert(projects => {name => 'My-Dist'});
    is($orm->handle('projects')->where({name => 'my-dist'})->first->field('name'), 'My-Dist', "Project names match in any case");

    my $run = $orm->insert(runs => {user_id => $user->field('user_id'), project_id => $project->field('project_id'), parameters => {harness => {a => 1}}, status => 'complete'});
    ok($run->field('run_ord'), "runs.run_ord is numbered");
    is($run->field('mode'),       'qvfd',                "mode defaults to qvfd");
    is($run->field('parameters'), {harness => {a => 1}}, "JSON round-trips");
    isa_ok($run->field('added')->datetime_ref, ['DateTime'], "added is a timestamp, defaulted");
    ok(!$run->field('pinned'), "booleans default false");

    my $run2 = $orm->insert(runs => {user_id => $user->field('user_id'), project_id => $project->field('project_id')});
    ok($run2->field('run_ord') > $run->field('run_ord'), "run_ord counts up");

    my $file = $orm->insert(test_files => {filename => 't/Foo.t'});
    ok(dies { $orm->insert(test_files => {filename => 't/Foo.t'}) },  "test file names are unique");
    ok(lives { $orm->insert(test_files => {filename => 't/foo.t'}) }, "and case-sensitive");

    my $job = $orm->insert(
        jobs => {
            job_key      => '01234567-89ab-7def-8123-456789abcdef',
            job_id       => '01234567-89ab-7def-8123-456789abcde0',
            job_ord      => 1,
            run_id       => $run->field('run_id'),
            test_file_id => $file->field('test_file_id'),
            launch       => '2024-01-02 03:04:05',
        }
    );
    is($job->field('job_key'),                    '01234567-89ab-7def-8123-456789abcdef', "A given UUID key is kept");
    is($job->file,                                't/Foo.t',                              "file() follows the test file");
    is($job->short_file,                          'Foo.t',                                "short_file()");
    is($job->field('launch')->datetime_ref->hour, 3,                                      "A timestamp round-trips");

    my @events = map { $orm->insert(events => {job_key => $job->field('job_key'), event_ord => $_, facets => {assert => {pass => 1, details => "e$_"}}, is_subtest => $_ == 1 ? 1 : 0, nested => 0}) } 1 .. 2;
    my $child  = $orm->insert(events => {job_key => $job->field('job_key'), event_ord => 3, parent_id => $events[0]->field('event_id'), nested => 1});
    is($child->parent->field('event_id'),                                                       $events[0]->field('event_id'), "An event finds its parent");
    is($child->follow_fk('events', link => {parent_id => 'event_id'})->only->field('event_id'), $events[0]->field('event_id'), "through the declared self link");

    is($events[0]->parent, undef, "An event with no parent has none");

    my @ords = map { $_->field('insert_ord') } @events;
    ok($ords[0] && $ords[1] > $ords[0], "events.insert_ord counts up");

    my $line = $events[1]->line_data;
    is($line->{event_id}, $events[1]->field('event_id'), "line_data() names the event");
    is($line->{is_fail},  0,                             "and reads the facets");

    $orm->insert(binaries => {event_id => $events[1]->field('event_id'), filename => 'x.png', data => "\x00\xff", is_image => 1});
    $events[1]->update({has_binary => 1});
    my $bin_lines = $events[1]->line_data->{lines};
    is($bin_lines->[-1]->[1], 'IMAGE', "line_data() lists binaries");

    $orm->insert(job_fields => {job_key => $job->field('job_key'), name => 'f', data => {x => 1}});
    is([map { ${$_->{data}} } @{$job->short_job_fields}], [1], "short_job_fields() flags data");

    my $glance = $job->glance_data;
    is($glance->{file}, 't/Foo.t', "glance_data()");

    my $json = $run->TO_JSON;
    is($json->{user},    'Bob',     "Run TO_JSON names the user");
    is($json->{project}, 'My-Dist', "and the project");
    like($json->{added}, qr/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/, "Run TO_JSON() sends a time as UTC text ending in Z");
    is(ref($json->{pinned}), 'JSON::PP::Boolean', "and a boolean as a JSON boolean");

    my $class = 'Test2::Harness::UI::ORM::Table::Run';
    is($class->batch_json([$run2, $run]), [$run2->TO_JSON, $run->TO_JSON], "batch_json() renders many runs as TO_JSON() does");
    is($class->batch_json([]),            [],                              "batch_json() of no runs");

    my $job2 = $orm->insert(jobs => {job_id => '01234567-89ab-7def-8123-456789abcde1', job_ord => 2, run_id => $run->field('run_id'), name => 'no file'});
    is(
        Test2::Harness::UI::ORM::Table::Job->batch_glance_data([$job2, $job]),
        [$job2->glance_data, $job->glance_data],
        "batch_glance_data() renders many jobs as glance_data() does",
    );
    is($job2->glance_data->{file}, undef, "A job with no test file has no file");

    my $found = $orm->vague_run_search(project_name => 'My-Dist', username => 'Bob');
    is($found->field('run_id'), $run->field('run_id'), "vague_run_search() by names");
    is($orm->vague_run_search(source => $run->field('run_id'))->field('run_id'),   $run->field('run_id'), "by run id");
    is($orm->vague_run_search(source => 'my-dist', query => {}, list => 1)->count, 2,                     "a list by project name");

    is($run->rerun_data, {'t/Foo.t' => {}}, "rerun_data()");
    $orm->insert(jobs => {job_id => $job->field('job_id'), job_try => 1, job_ord => 3, run_id => $run->field('run_id'), test_file_id => $file->field('test_file_id'), ended => '2024-01-02 03:04:06', fail => 1});
    is($run->rerun_data, {'t/Foo.t' => {retry => 1, end => 1, fail => 1}}, "rerun_data() counts retries and how jobs ended");

    $job->normalize_to_mode(mode => 'qvfds');
    is([sort map { $_->field('event_ord') } $job->follow_fk('events')->all], [1], "normalize_to_mode() keeps the top subtest in qvfds");

    my $sf  = $orm->insert(source_files     => {filename => 'lib/Foo.pm'});
    my $ss  = $orm->insert(source_subs      => {subname  => 'foo'});
    my $mgr = $orm->insert(coverage_manager => {package  => 'My::Manager'});
    $orm->insert(
        coverage => {
            run_id              => $run->field('run_id'),
            test_file_id        => $file->field('test_file_id'),
            source_file_id      => $sf->field('source_file_id'),
            source_sub_id       => $ss->field('source_sub_id'),
            coverage_manager_id => $mgr->field('coverage_manager_id'),
            metadata            => ['x'],
        }
    );
    is(
        [$run->coverage_data],
        [{test => 't/Foo.t', aggregator => 'Test2::Harness::Log::CoverageAggregator::ByTest', manager => 'My::Manager', files => {'lib/Foo.pm' => {foo => ['x']}}}],
        "coverage_data()",
    );
    is($orm->find(coverage => $orm->handle('coverage')->one->field('coverage_id'))->human_fields->{source_sub}, 'foo', "human_fields()");

    $run->update({has_coverage => 1});
    is($project->last_covered_run->field('run_id'), $run->field('run_id'), "last_covered_run()");

    $job->update({duration => 2});
    is($project->durations,                             {'t/Foo.t' => 'SHORT'},                                 "durations()");
    is($project->durations(user => 'Bob', median => 1), {lookup    => {'t/Foo.t' => 2}, sorted => ['t/Foo.t']}, "durations() of a user, as times");

    require Test2::Harness::UI::ORM::Table::Job;
    my @status = qw/pending running complete broken canceled/;
    $orm->insert(jobs => {job_id => lc(gen_uuid()), job_ord => 10 + $_, run_id => $run2->field('run_id'), status => $status[$_]}) for reverse 0 .. $#status;
    is(
        [map { $_->field('status') } $orm->handle('jobs')->where({run_id => $run2->field('run_id')})->order_by({-asc => Test2::Harness::UI::ORM::Table::Job->status_order_sql})->all],
        \@status,
        "status_order_sql() sorts jobs in the declared status order",
    );

    # yath writes upper-case ids, and SQLite compares them as text.
    my $upper = '01A23A85-8476-77D1-B997-8E09D111951D';
    $orm->insert(hosts => {host_id => $upper, hostname => 'upper'});
    $config->disconnect;
    is($config->orm->find(hosts => lc $upper)->field('hostname'), 'upper', "An id written in upper case is found in lower case");
};

done_testing;
